#requires -Version 5.1
# 5.19.2 VPN check: Wi-Fi text parsing, leak verdicts (pure logic), network rows, live read-only network info.
# The online connection check is not called here (it only runs when the user presses the button).
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-vpn-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp
try{
    # 1. netsh text.
    $w=ConvertFrom-YumWlanInterfaces -Lines @('    Name                   : Wi-Fi','    State                  : connected','    SSID                   : Airport Free WiFi','    BSSID                  : 00:11:22:33:44:55','    Authentication         : Open','    Cipher                 : None')
    Assert-That ($w.Connected -and $w.Ssid -eq 'Airport Free WiFi' -and $w.Authentication -eq 'Open') 'Open Wi-Fi read from netsh.'
    $w2=ConvertFrom-YumWlanInterfaces -Lines @('    State                  : connected','    SSID                   : Home','    Authentication         : WPA2-Personal')
    Assert-That ($w2.Authentication -eq 'WPA2-Personal') 'Password Wi-Fi read from netsh.'

    # 2. Verdicts.
    $homeConn=[pscustomobject]@{Ok=$true;Ip='1.2.3.4';Country='Canada';City='Toronto';Org='Home ISP Inc';MullvadExit=$false;Blacklisted=$false;Message=''}
    $vpn=[pscustomobject]@{Ok=$true;Ip='5.6.7.8';Country='Switzerland';City='Zurich';Org='M247 Europe';MullvadExit=$false;Blacklisted=$false;Message=''}
    $v=Get-YumVpnVerdict -Conn $homeConn -Tunnels @() -HomeOrgs @(); Assert-That ($v.State -eq 'Info' -and $v.Text -match 'real connection' -and -not $v.Leak) 'No VPN: your real connection.'
    $v=Get-YumVpnVerdict -Conn $vpn -Tunnels @('ProtonVPN Tunnel') -HomeOrgs @('Home ISP Inc') -Reach 'All'; Assert-That ($v.State -eq 'Good' -and $v.StateText -eq 'Protected') 'VPN working.'
    $v=Get-YumVpnVerdict -Conn $homeConn -Tunnels @('ProtonVPN Tunnel') -HomeOrgs @('Home ISP Inc'); Assert-That ($v.State -eq 'Bad' -and $v.Leak -and $v.Text -match 'Home ISP Inc') 'Leak: VPN on but websites see your own provider.'
    $v=Get-YumVpnVerdict -Conn ([pscustomobject]@{Ok=$false;Message='offline'}) -Tunnels @() -HomeOrgs @(); Assert-That ($v.State -eq 'Info' -and $v.StateText -eq 'No answer') 'No answer is not a verdict.'
    # 2b. 5.28.7: YUMRAM's own check (no Mullvad): Cloudflare's trace page, the registries' owner lookup, DNS leaks.
    $tr=ConvertFrom-YumTraceText -Text "fl=1f1`nh=1.1.1.1`nip=203.0.113.7`nts=1.2`nloc=CA`ncolo=YYZ`nwarp=off`n"
    Assert-That ($tr.Ip -eq '203.0.113.7' -and $tr.Country -eq 'CA' -and (Get-YumCountryName -Code $tr.Country) -eq 'Canada') 'Trace page read.'
    Assert-That ((ConvertFrom-YumTraceText -Text '<html>blocked</html>').Ip -eq '' -and (ConvertFrom-YumTraceText -Text "ip=not-an-ip`n").Ip -eq '') 'A page without a real address gives none.'
    $arin=('{"name":"SS-2296","entities":[{"roles":["registrant"],"vcardArray":["vcard",[["version",{},"text","4.0"],["fn",{},"text","SpaceX Services, Inc."]]],"entities":[{"roles":["abuse"],"vcardArray":["vcard",[["fn",{},"text","Abuse Contact"]]]}]}]}' | ConvertFrom-Json)
    Assert-That ((ConvertFrom-YumRdapOwner -Data $arin) -eq 'SpaceX Services, Inc.') 'Owner from an ARIN answer.'
    $ripe=('{"name":"MULLVA-194-242-2-0","entities":[{"roles":["abuse"],"vcardArray":["vcard",[["fn",{},"text","Mullvad VPN AB abuse handling"]]]},{"roles":["registrant"],"vcardArray":["vcard",[["fn",{},"text","Mullvad VPN AB"]]]},{"roles":["technical"],"vcardArray":["vcard",[["fn",{},"text","PREFIXBROKER-MNT"]]]}]}' | ConvertFrom-Json)
    Assert-That ((ConvertFrom-YumRdapOwner -Data $ripe) -eq 'Mullvad VPN AB') 'Owner from a RIPE answer skips the abuse contact.'
    Assert-That ((ConvertFrom-YumRdapOwner -Data ('{"name":"NET-X"}' | ConvertFrom-Json)) -eq 'NET-X' -and (ConvertFrom-YumRdapOwner -Data $null) -eq '') 'No entities: the network name; nothing: empty.'
    $dnsHome=@([pscustomobject]@{Ip='74.125.0.1';Org='Google LLC'})
    $c1=[pscustomobject]@{Ok=$true;Ip='1.2.3.4';Country='Canada';City='';Org='Home ISP Inc';Ip6='';Org6='';Dns=$dnsHome;Message=''}
    $v=Get-YumVpnVerdict -Conn $c1 -Tunnels @() -HomeOrgs @(); Assert-That ($v.Text -match 'answered by Google LLC' -and $v.Text -notmatch '\.\.') ('No VPN names the DNS: {0}' -f $v.Text)
    $warp=[pscustomobject]@{Ok=$true;Ip='104.28.0.1';Country='Canada';City='';Org='Cloudflare, Inc.';Ip6='2a09:bac1::1';Org6='Cloudflare, Inc.';Dns=@([pscustomobject]@{Ip='172.70.0.1';Org='Cloudflare, Inc.'});Message=''}
    $v=Get-YumVpnVerdict -Conn $warp -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc') -HomeDns @('Google LLC') -Reach 'All'; Assert-That ($v.State -eq 'Good' -and $v.Text -match 'answered by Cloudflare') ('VPN with its own DNS and IPv6 is protected: {0}' -f $v.Text)
    $v=Get-YumVpnVerdict -Conn $warp -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc') -HomeDns @('Cloudflare, Inc.') -Reach 'All'; Assert-That ($v.State -eq 'Good') 'Home DNS by the VPN''s own company is no leak.'
    $dl=[pscustomobject]@{Ok=$true;Ip='104.28.0.1';Country='Canada';City='';Org='Cloudflare, Inc.';Ip6='';Org6='';Dns=@([pscustomobject]@{Ip='24.0.0.53';Org='Home ISP DNS Inc.'});Message=''}
    $v=Get-YumVpnVerdict -Conn $dl -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc') -HomeDns @('Home ISP DNS Inc.'); Assert-That ($v.State -eq 'Bad' -and $v.StateText -eq 'DNS leak' -and $v.Leak -and $v.Text -match 'Home ISP DNS Inc\., the same' -and $v.Text -notmatch '\.\.') ('DNS leak found, the name kept whole: {0}' -f $v.Text)
    # GitHub #47: public DNS at home and on the VPN is no leak; neither is IPv6 named differently by the registry.
    $gdns=[pscustomobject]@{Ok=$true;Ip='104.28.0.1';Country='Canada';City='';Org='Cloudflare, Inc.';Ip6='';Org6='';Dns=$dnsHome;Message=''}
    $v=Get-YumVpnVerdict -Conn $gdns -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc') -HomeDns @('Google LLC') -Reach 'All'; Assert-That ($v.State -eq 'Good') ('Google DNS at home and on the VPN is no leak: {0}' -f $v.Text)
    $warp6=[pscustomobject]@{Ok=$true;Ip='104.28.0.1';Country='Canada';City='';Org='Cloudflare, Inc.';Ip6='2a09:bac0::1';Org6='CLOUDFLAREWARP';Dns=@([pscustomobject]@{Ip='172.70.0.1';Org='Cloudflare, Inc.'});Message=''}
    $v=Get-YumVpnVerdict -Conn $warp6 -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc') -Reach 'All'; Assert-That ($v.State -eq 'Good' -and $v.Text -notmatch '\.\.') ('YUMRAM VPN with IPv6 is protected, no double dots: {0}' -f $v.Text)
    # QA #47: your own provider counts even when it also runs public DNS (Level 3 / Lumen); "Google Fiber" is a provider.
    $lvl=[pscustomobject]@{Ok=$true;Ip='104.28.0.1';Country='United States';City='';Org='Cloudflare, Inc.';Ip6='';Org6='';Dns=@([pscustomobject]@{Ip='4.2.2.2';Org='Level 3 Parent, LLC'});Message=''}
    $v=Get-YumVpnVerdict -Conn $lvl -Tunnels @('YUMRAM') -HomeOrgs @('Level 3 Parent, LLC') -HomeDns @(); Assert-That ($v.StateText -eq 'DNS leak') ('A Lumen customer''s DNS going to Level 3 is a leak: {0}' -f $v.Text)
    $v=Get-YumVpnVerdict -Conn $lvl -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc') -HomeDns @('Level 3 Parent, LLC') -Reach 'All'; Assert-That ($v.State -eq 'Good') 'Level 3 as public DNS of someone else''s home is no leak.'
    $v=Get-YumVpnVerdict -Conn ([pscustomobject]@{Ok=$true;Ip='1.2.3.4';Country='Canada';City='';Org='SpaceX Services, Inc.';Ip6='';Org6='';Dns=@();Message=''}) -Tunnels @('YUMRAM') -HomeOrgs @('SpaceX Services, Inc.')
    Assert-That ($v.Text -match '\(SpaceX Services, Inc\.\)') ('The provider''s name is kept whole: {0}' -f $v.Text)
    Assert-That (-not (Test-YumPublicDnsOwner 'Google Fiber Inc.')) 'Google Fiber is a provider, not public DNS.'
    Assert-That ((Test-YumPublicDnsOwner 'Google LLC') -and (Test-YumPublicDnsOwner 'Cloudflare, Inc.') -and (Test-YumPublicDnsOwner 'Quad9') -and -not (Test-YumPublicDnsOwner 'Rogers Communications Canada Inc.') -and -not (Test-YumPublicDnsOwner 'SpaceX Services, Inc.')) 'Public DNS services are told from providers.'
    $odd=[pscustomobject]@{Ok=$true;Ip='1.2.3.4';Country='Canada';City='';Org='X';Ip6='';Org6='';Dns=@($null,[pscustomobject]@{Ip='1.1.1.1'},'text');Message=''}
    Assert-That ((Get-YumVpnVerdict -Conn $odd -Tunnels @('YUMRAM') -HomeOrgs @() -Reach 'All').State -eq 'Good') 'Odd DNS entries do not stop the check.'
    $v6=[pscustomobject]@{Ok=$true;Ip='104.28.0.1';Country='Canada';City='';Org='Cloudflare, Inc.';Ip6='2605:59c0::1';Org6='Home ISP Inc';Dns=@();Message=''}
    $v=Get-YumVpnVerdict -Conn $v6 -Tunnels @('YUMRAM') -HomeOrgs @('Home ISP Inc'); Assert-That ($v.State -eq 'Bad' -and $v.StateText -eq 'IPv6 leak' -and $v.Text -match 'Home ISP Inc') ('IPv6 leak found: {0}' -f $v.Text)
    $vpnRows=@(New-YumVpnRows -Place $null -Tunnels @('YUMRAM') -Conn $dl -HomeOrgs @('Home ISP Inc') -HomeDns @('Home ISP DNS Inc.'))
    Assert-That (@($vpnRows | Where-Object { $_.Name -eq 'What websites see' -and $_.State -eq 'Bad' }).Count -eq 1) 'The row shows the DNS leak.'
    $vpnSrc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Vpn.ps1'))+[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))+[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
    Assert-That ($vpnSrc -notmatch '(?i)am\.i\.mullvad|mullvad\.net/en/check|YumVpnFullTestUrl|Full leak test in the browser|Mullvad''s public') 'No check or leak test from Mullvad''s site any more.'

    # 3. Rows.
    $open=[pscustomobject]@{Name='Airport Free WiFi';Wifi=$true;Open=$true;Authentication='Open';Category='Public';Online=$true}
    $r=@(New-YumVpnRows -Place $open -Tunnels @())
    $net=@($r | Where-Object { $_.Name -eq 'This network' })[0]; $see=@($r | Where-Object { $_.Name -eq 'What websites see' })[0]
    Assert-That ($net.State -eq 'Warning' -and $net.StateText -eq 'Open Wi-Fi') 'Open Wi-Fi without VPN is flagged.'
    Assert-That ($see.Action -eq 'vpncheck' -and $see.StateText -eq 'Not checked') 'Connection check waits for the button.'
    $r2=@(New-YumVpnRows -Place $open -Tunnels @('ProtonVPN Tunnel') -Conn $vpn -HomeOrgs @('Home ISP Inc') -Reach 'All')
    Assert-That (@($r2 | Where-Object { $_.Name -eq 'This network' })[0].State -eq 'Good') 'Open Wi-Fi with VPN on is fine.'
    # 5.28.9 (TODO 170): the warning has its fix button; a fine network has none.
    Assert-That ($net.Action -eq 'vpnpower' -and $net.ActionText -eq 'Connect the VPN' -and -not [string]@($r2 | Where-Object { $_.Name -eq 'This network' })[0].Action) 'Open Wi-Fi warning: a Connect the VPN button.'
    $spx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($spx -match "(?s)'vpnpower' \{.{0,400}Where-Object \{ \`$_\.On \}.{0,200}Invoke-YumVpnBigPower -State \`$State" -and $spx -match "Show-YumTrayNotice -Title 'YUMRAM - open Wi-Fi'[^\r\n]*-OnClick 'vpn'") 'vpnpower connects only (never a disconnect); the open Wi-Fi notice opens the VPN page.'
    Assert-That (@($r2 | Where-Object { $_.Name -eq 'What websites see' })[0].StateText -eq 'Protected') 'Checked row shows the verdict.'

    # 4. State file round trip.
    Save-YumVpnState -State ([pscustomobject]@{HomeOrgs=@('Home ISP Inc');WarnedWifi=@('Airport Free WiFi')})
    $s=Get-YumVpnState; Assert-That (@($s.HomeOrgs) -contains 'Home ISP Inc' -and @($s.WarnedWifi) -contains 'Airport Free WiFi') 'VPN state saved.'
    Assert-That (@($s.HomeDns).Count -eq 0) 'An older state file without HomeDns still loads (5.28.7).'
    Save-YumVpnState -State ([pscustomobject]@{HomeOrgs=@('Home ISP Inc');HomeDns=@('Google LLC');WarnedWifi=@()}); Assert-That (@((Get-YumVpnState).HomeDns) -contains 'Google LLC') 'Home DNS remembered.'

    # 5. Live, read-only.
    $pl=Get-YumNetworkPlace; $t=@(Get-YumVpnTunnels)
    Assert-That ($null -ne $pl) 'Network read.'

    # 6. Wiring.
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($sp -match "'vpncheck'" -and $sp -match "'openvpn' { Open-YumPage -Key 'Vpn' }" -and $sp -cnotmatch "'vpnapp'" -and $sp -match 'function Invoke-YumOpenWifiWatch') 'Security page wired.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumOpenWifiWatch') 'Open Wi-Fi watch runs from the window timer.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'Core\\Vpn\.ps1') 'VPN module loads.'

    # 5.27.8: internet speed test - pure parts only (no network in tests).
    $ps=Get-YumPingStats -Values @(50,52,48,7000,51,49,53,50)
    Assert-That ($ps.Ping -ge 49 -and $ps.Ping -le 52 -and $ps.Jitter -lt 10) ('One stalled ping must not blow up jitter: {0} / {1}' -f $ps.Ping,$ps.Jitter)
    Assert-That ((Get-YumMedian -Values @(3,1,2)) -eq 2 -and (Get-YumMedian -Values @(1,2,3,4)) -eq 2.5) 'Median.'
    $fast=[pscustomobject]@{Ok=$true;DownMbps=300;UpMbps=40;PingMs=12;JitterMs=2;Colo='YYZ';MB=200;Message=''}
    $v=Get-YumSpeedVerdict -Result $fast
    Assert-That ($v.State -eq 'Good' -and $v.Text -match '4K video' -and $v.Text -match 'online games' -and $v.Text -match 'YYZ' -and $v.Text -notmatch 'Not enough') ('Fast line: {0}' -f $v.Text)
    $slow=[pscustomobject]@{Ok=$true;DownMbps=2;UpMbps=0.5;PingMs=180;JitterMs=40;Colo='';MB=5;Message=''}
    $v=Get-YumSpeedVerdict -Result $slow -VpnOn $true
    Assert-That ($v.State -eq 'Warning' -and $v.Text -match 'Not enough for HD video' -and $v.Text -match 'video calls' -and $v.Text -match 'through your VPN') ('Slow line: {0}' -f $v.Text)
    $v=Get-YumSpeedVerdict -Result ([pscustomobject]@{Ok=$false;Message='The speed test did not finish: offline'})
    Assert-That ($v.State -eq 'Info' -and $v.Text -match 'did not finish') 'A failed test says so.'
    $r0=New-YumSpeedRow; Assert-That ($r0.Action -eq 'speedtest' -and $r0.Name -eq 'Internet speed' -and $r0.StateText -eq 'Not tested') 'Speed row before a test.'
    $r1=New-YumSpeedRow -Result $fast; Assert-That ($r1.ActionText -eq 'Test again' -and $r1.StateText -eq '300 Mbps') ('Speed row after a test: {0}' -f $r1.StateText)
    # 5.27.8: simple VPN view - Location picker: the free VPN first as "Fastest", then countries; setup row when not added.
    $warpName=Get-YumWireGuardTunnelName -FileName ($script:YumWarpTunnelFile+'.conf')
    $wgRows=@((New-YumSecurityRow -Area Network -Name 'VPN tunnel: Japan - Proton VPN free' -State Info -Text 'x' -Action 'wgconnect' -Data ([pscustomobject]@{Name='JP-FREE-3'})),
              (New-YumSecurityRow -Area Network -Name 'VPN tunnel: Free VPN - nearest location (Cloudflare)' -State Good -Text 'x' -Action 'wgdisconnect' -Data ([pscustomobject]@{Name=$warpName})))
    $vp=@(Get-YumVpnPlaces -WgRows $wgRows)
    Assert-That ($vp.Count -eq 2 -and $vp[0].Warp -and $vp[0].On -and $vp[0].Label -like 'Fastest*' -and $vp[1].Label -eq 'Japan - Proton VPN free' -and -not $vp[1].On) ('Places: {0}' -f (($vp | ForEach-Object Label) -join ' | '))
    $vp=@(Get-YumVpnPlaces -WgRows @((New-YumSecurityRow -Area Network -Name 'Free VPN (built into YUMRAM)' -State Warning -Text 'x' -Action 'warpon')))
    Assert-That ($vp.Count -eq 1 -and $vp[0].Row.Action -eq 'warpon' -and $vp[0].Label -like 'Fastest*') 'Before the free VPN is set up, Fastest sets it up.'
    $vx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
    foreach($n in 'SimplePanel','DetailedPanel','HeroCard','BigPower','Place','TileSeen','TileSpeed','TileNet','AutoOpenWifi','ViewMode'){ Assert-That ($vx -match ('x:Name="{0}"' -f $n) -and $sp -match ("'{0}'" -f $n)) ("Simple VPN view control wired: {0}" -f $n) }
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1')) -match "Pages\['Vpn'\]") 'Switching Simple/Detailed refreshes the VPN page.'
    # 5.27.8: the free VPN checks itself (launch + daily). Not set up = 'None'; a made-up device = 'Gone' when online.
    $realCfg=$script:Yum.ConfigDirectory; $wtmp=Join-Path $env:TEMP ('yum-warp-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $wtmp | Out-Null
    try{
        $script:Yum.ConfigDirectory=$wtmp
        Assert-That ((Test-YumWarpRegistration) -eq 'None') 'No free VPN set up = None.'
        $sec=ConvertTo-SecureString -String (@{Id='00000000-0000-0000-0000-000000000000';Token='00000000-0000-0000-0000-000000000000'} | ConvertTo-Json -Compress) -AsPlainText -Force
        [IO.File]::WriteAllText((Get-YumWarpAccountPath),(ConvertFrom-SecureString -SecureString $sec))
        $wr=Test-YumWarpRegistration; Assert-That ($wr -in 'Gone','Unknown') ('A made-up device is never Ok: {0}' -f $wr)
        if(Test-YumInternetReach -TimeoutMs 1500){ Assert-That ($wr -eq 'Gone') ('Online, Cloudflare says a made-up device is gone: {0}' -f $wr) }
    } finally { $script:Yum.ConfigDirectory=$realCfg; Remove-Item -LiteralPath $wtmp -Recurse -Force -ErrorAction SilentlyContinue }
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumWarpHealthWatch' -and $sp -match "'warprepair'" -and $sp -match "WarpHealth'\] -eq 'Gone'") 'The daily free-VPN check and its one-click repair are wired.'
    Assert-That ($sp -match 'if\(-not \$ok -and -not \$a\.Keep\)\{ \$off=Set-YumWireGuardTunnelState -Name \$a\.Name -Connect \$false \}' -and $sp -match 'switched it off to give your internet back') 'A fresh Connect to a VPN server that never answers is switched off so the internet comes back (5.28.9: not a Reconnect with the kill switch).'
    Assert-That ($sp -match "'speedtest'" -and $sp -match "State\['Speed'\]" -and [IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')) -match 'x:Name="HeroSpeed"') 'Speed test wired into the VPN page.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
# 5.27.9: the free VPN looks sites up with Cloudflare's malware-blocking resolvers.
$wt=New-YumWarpConfigText -PrivateKey 'k' -Warp ([pscustomobject]@{V4='172.16.0.2';V6='2606:4700:110::1';PeerKey='p';Endpoint='engage.cloudflareclient.com:2408'})
Assert-That ($wt -match '(?m)^DNS = 1\.1\.1\.2, 1\.0\.0\.2, 2606:4700:4700::1112\r?$') ('Free VPN uses malware-blocking DNS: ' + (($wt -split "`n") -match '^DNS'))
# 5.28.9 (TODO 174): why a tunnel did not start, in plain words - no Windows error numbers.
$ve=@{
    'kill switch: commit failed (0x80320009)'='internet block could not be set up'
    'the tunnel adapter could not be made (1168)'='network connection'
    'WireGuard did not accept the config (87)'='network connection'
    'no private key'='not complete or not valid'
    'the server name could not be looked up - is the internet on?'='could not be found'
    'the service could not be opened (5)'='service'
    '2 filters were added meanwhile and are still there'='An earlier VPN internet block is still on'
    'the tunnel''s service program was not found'='Remove this VPN and add it again'
    'something else (0x1234)'='could not start'
}
foreach($k in $ve.Keys){ $vt=ConvertTo-YumVpnErrorText -Text $k; Assert-That ($vt -match [regex]::Escape($ve[$k]) -and $vt -notmatch '0x|\(\d+\)|\d{3,}') ('VPN error in plain words: {0} -> {1}' -f $k,$vt) }
Assert-That ((ConvertTo-YumVpnErrorText -Text 'The VPN server did not answer, so the tunnel switched itself off to give your internet back.') -match '^The VPN server did not answer') 'The engine''s own plain sentence is kept.'
$l=Get-YumTunnelLiveness -Tunnel ([pscustomobject]@{Name='t';Engine='YUMRAM';KillSwitch=$true;Running=$false;Error='kill switch: commit failed (0x80320009)'}) -Now (Get-Date)
Assert-That ($l.Text -match '^Did not connect\. ' -and $l.Text -notmatch '0x') ('Did not connect: plain words. {0}' -f $l.Text)
$wgs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1'))
$spg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($spg -match [regex]::Escape("' Click to open the VPN page, then press Connect.'") -and $spg -notmatch 'Click here to connect it') 'Open Wi-Fi tray note: says the click opens the VPN page (it does not connect by itself).'
Assert-That ($wgs -notmatch "'The administrator step stopped before it finished \(code" -and $wgs -match "Write-YumLog \('VPN administrator step: stopped with exit code") 'Admin step: no code on screen, the code goes to the log.'
# 5.28.4 (GitHub #11): "Connected" only while the server answers.
$now=Get-Date
$tn={ param($run,$hs,$st,$eng,$ks) [pscustomobject]@{Name='t';Engine='YUMRAM';KillSwitch=$ks;Running=$run;Error='';LastHandshake=$hs;Started=$st;EngineState=$eng} }
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $now.AddSeconds(-40) $now.AddMinutes(-10) 'Connected' $true) -Now $now
Assert-That ($l.Level -eq 'Good' -and $l.StateText -eq 'Connected' -and $l.Text -match 'server answered') ('Recent handshake: connected. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $now.AddMinutes(-9) $now.AddMinutes(-30) 'Connected' $true) -Now $now
Assert-That ($l.Level -eq 'Warning' -and $l.StateText -eq 'No answer' -and $l.Text -match 'no internet until it does') ('Old handshake: no answer, kill switch blocks. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $null $now.AddSeconds(-20) 'Connecting' $true) -Now $now
Assert-That ($l.Level -eq 'Info' -and $l.StateText -eq 'Connecting') ('Just started: connecting. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $null $now.AddMinutes(-3) 'Connecting' $false) -Now $now
Assert-That ($l.Level -eq 'Warning' -and $l.StateText -eq 'No answer' -and $l.Text -notmatch 'kill switch') ('Never answered: warning. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $false $null $null '' $true) -Now $now
Assert-That ($l.StateText -eq 'Off' -and $l.Text -match '^Not connected') 'Stopped: off.'
# 5.28.9 (GitHub #60): no handshake for 3 minutes while bytes go out and none come back = no answer (not after 5 minutes).
$sm={ param([int[]]$Secs,[long[]]$Rx,[long[]]$Tx) for($i=0;$i -lt $Secs.Count;$i++){ [pscustomobject]@{At=$now.AddSeconds(-$Secs[$i]);Rx=$Rx[$i];Tx=$Tx[$i]} } }
$hs3=$now.AddSeconds(-200)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $hs3 $now.AddMinutes(-30) 'Connected' $true) -Now $now -Samples @(& $sm @(45,30,15,0) @(5000,5000,5000,5000) @(9000,9300,9600,9900))
Assert-That ($l.Level -eq 'Warning' -and $l.StateText -eq 'No answer' -and $l.Text -match 'Reconnect') ('Sending, nothing back, handshake 200 s old: no answer. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $hs3 $now.AddMinutes(-30) 'Connected' $true) -Now $now -Samples @(& $sm @(45,30,15,0) @(5000,5100,5200,5300) @(9000,9300,9600,9900))
Assert-That ($l.Level -eq 'Good') ('Bytes still come back: connected. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $hs3 $now.AddMinutes(-30) 'Connected' $true) -Now $now -Samples @(& $sm @(45,30,15,0) @(5000,5000,5000,5000) @(9000,9000,9000,9000))
Assert-That ($l.Level -eq 'Good') ('Idle (nothing sent): connected. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $hs3 $now.AddMinutes(-30) 'Connected' $true) -Now $now -Samples @(& $sm @(20,10,0) @(5000,5000,5000) @(9000,9300,9600))
Assert-That ($l.Level -eq 'Good') ('Less than 30 s of samples: not judged yet. {0}' -f $l.Text)
$l=Get-YumTunnelLiveness -Tunnel (& $tn $true $now.AddSeconds(-150) $now.AddMinutes(-30) 'Connected' $true) -Now $now -Samples @(& $sm @(45,30,15,0) @(5000,5000,5000,5000) @(9000,9300,9600,9900))
Assert-That ($l.Level -eq 'Good') ('Handshake 150 s old (WireGuard renews at 120 s): still connected. {0}' -f $l.Text)
# The samples kept per tunnel: one per 5 s, 3 minutes, restarted when the counters go down.
$keep=$script:Yum['VpnTraffic']; $script:Yum['VpnTraffic']=$null
try{
    Add-YumTunnelTrafficSample -Name 'q' -Rx 10 -Tx 10 -Now $now.AddSeconds(-200)
    Add-YumTunnelTrafficSample -Name 'q' -Rx 10 -Tx 20 -Now $now.AddSeconds(-40)
    Add-YumTunnelTrafficSample -Name 'q' -Rx 10 -Tx 25 -Now $now.AddSeconds(-38)
    Add-YumTunnelTrafficSample -Name 'q' -Rx 10 -Tx 30 -Now $now
    $q=@($script:Yum['VpnTraffic']['q'])
    Assert-That ($q.Count -eq 2 -and [long]$q[1].Tx -eq 30) ('Samples older than 3 minutes go, closer than 5 s are skipped (got {0}).' -f $q.Count)
    Assert-That (Test-YumTunnelSendingUnanswered -Name 'q') 'Kept samples: sending without an answer is seen.'
    Add-YumTunnelTrafficSample -Name 'q' -Rx 0 -Tx 0 -Now $now.AddSeconds(10)
    Assert-That (@($script:Yum['VpnTraffic']['q']).Count -eq 1 -and -not (Test-YumTunnelSendingUnanswered -Name 'q')) 'Counters that went down (a restart) start over.'
} finally { $script:Yum['VpnTraffic']=$keep }
$w=& $tn $true $null $null '' $true; $w.Engine='WireGuard'
Assert-That ((Get-YumTunnelLiveness -Tunnel $w -Now $now).StateText -eq 'Connected') 'A WireGuard-app tunnel reports no handshake: service state only.'
# 5.28.9 (GitHub #61): the engine stopped (crash, kill) and its kill switch still blocks: "Blocked", and Disconnect still shows.
$b=& $tn $false $null $now.AddMinutes(-5) 'Connected' $true; $b | Add-Member -NotePropertyName Blocked -NotePropertyValue $true
$l=Get-YumTunnelLiveness -Tunnel $b -Now $now
Assert-That ($l.Level -eq 'Warning' -and $l.StateText -eq 'Blocked' -and $l.Text -match 'VPN stopped unexpectedly' -and $l.Text -match 'Press Reconnect, or turn the VPN off') ('Blocked: warning with the way out. {0}' -f $l.Text)
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\WireGuard.ps1')) -match "\`$isOn=\(\`$t\.Running -or \(\`$t\.PSObject\.Properties\['Blocked'\] -and \[bool\]\`$t\.Blocked\)\)") 'A blocked tunnel keeps its Disconnect button.'
$stDir=Join-Path $env:TEMP ('yumvpnst-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($stDir)
$realStatusFolder=${function:Get-YumVpnStatusFolder}
try{
    ${function:Get-YumVpnStatusFolder}={ $stDir }
    $put={ param($state,$ks,$eng,$ageSec) $f=Join-Path $stDir 'bt.json'; [IO.File]::WriteAllText($f,('{{"Name":"bt","State":"{0}","KillSwitch":{1},"Engine":"{2}"}}' -f $state,$(if($ks){'true'}else{'false'}),$eng)); [IO.File]::SetLastWriteTimeUtc($f,$now.ToUniversalTime().AddSeconds(-$ageSec)) }
    & $put 'Connected' $true '5.28.9.1' 90;  Assert-That (Test-YumTunnelBlockedByStoppedEngine -Name 'bt' -Now $now) 'Status Connected, kill switch on, not written for 90 s: blocked.'
    & $put 'Connecting' $true '5.28.10.0' 61; Assert-That (Test-YumTunnelBlockedByStoppedEngine -Name 'bt' -Now $now) 'Connecting counts too (a newer engine as well).'
    & $put 'Connected' $true '5.28.9.1' 30;  Assert-That (-not (Test-YumTunnelBlockedByStoppedEngine -Name 'bt' -Now $now)) 'Written 30 s ago: Windows may still restart it - not blocked yet.'
    & $put 'Connected' $false '5.28.9.1' 90; Assert-That (-not (Test-YumTunnelBlockedByStoppedEngine -Name 'bt' -Now $now)) 'Kill switch off: nothing blocks.'
    & $put 'Stopped' $true '5.28.9.1' 900;  Assert-That (-not (Test-YumTunnelBlockedByStoppedEngine -Name 'bt' -Now $now)) 'A clean stop: not blocked.'
    & $put 'Connected' $true '5.28.8.2' 900; Assert-That (-not (Test-YumTunnelBlockedByStoppedEngine -Name 'bt' -Now $now)) 'An engine from before 5.28.9.1 took its filters along: not blocked.'
    Assert-That (-not (Test-YumTunnelBlockedByStoppedEngine -Name 'nothere' -Now $now)) 'No status: not blocked.'
} finally { ${function:Get-YumVpnStatusFolder}=$realStatusFolder; Remove-Item -LiteralPath $stDir -Recurse -Force -ErrorAction SilentlyContinue }
# Disconnect of a stopped engine that left its kill switch: start then stop it (after a restart Windows may still have pending).
$pl1=Get-YumTunnelDisconnectPlan -ServiceStatus 'Running' -State 'Connected' -AgeSeconds 1
$pl2=Get-YumTunnelDisconnectPlan -ServiceStatus 'StartPending' -State '' -AgeSeconds 1
$pl3=Get-YumTunnelDisconnectPlan -ServiceStatus 'Stopped' -State 'Connected' -AgeSeconds 90
$pl4=Get-YumTunnelDisconnectPlan -ServiceStatus 'Stopped' -State 'Connecting' -AgeSeconds 4
$pl5=Get-YumTunnelDisconnectPlan -ServiceStatus 'Stopped' -State 'Stopped' -AgeSeconds 4
$pl6=Get-YumTunnelDisconnectPlan -ServiceStatus 'Stopped' -State 'Failed' -AgeSeconds 900
$pl7=Get-YumTunnelDisconnectPlan -ServiceStatus 'Stopped' -State 'Connected' -AgeSeconds -50
Assert-That ($pl1.Action -eq 'Stop' -and $pl2.Action -eq 'Stop' -and $pl1.WaitSeconds -eq 0) 'A running or starting engine is simply stopped.'
Assert-That ($pl3.Action -eq 'StartStop' -and $pl3.WaitSeconds -eq 0 -and $pl4.Action -eq 'StartStop' -and $pl4.WaitSeconds -eq 16 -and $pl7.WaitSeconds -eq 20) 'A stopped engine whose status still says on: started then stopped, after waiting out a pending restart (at most 20 s).'
Assert-That ($pl5.Action -eq 'None' -and $pl6.Action -eq 'None') 'A cleanly stopped or failed engine left nothing on: nothing to do.'
Write-Host ("VpnTest passed. Network: {0}, {1}; VPN tunnels up: {2}." -f $(if($pl.Wifi){'Wi-Fi'}else{'wired/other'}),$(if($pl.Open){'open'}else{'password'}),$t.Count)
