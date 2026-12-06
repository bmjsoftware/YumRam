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
    $v=Get-YumVpnVerdict -Conn $vpn -Tunnels @('ProtonVPN Tunnel') -HomeOrgs @('Home ISP Inc'); Assert-That ($v.State -eq 'Good' -and $v.StateText -eq 'Protected') 'VPN working.'
    $v=Get-YumVpnVerdict -Conn $homeConn -Tunnels @('ProtonVPN Tunnel') -HomeOrgs @('Home ISP Inc'); Assert-That ($v.State -eq 'Bad' -and $v.Leak -and $v.Text -match 'Home ISP Inc') 'Leak: VPN on but websites see your own provider.'
    $v=Get-YumVpnVerdict -Conn ([pscustomobject]@{Ok=$false;Message='offline'}) -Tunnels @() -HomeOrgs @(); Assert-That ($v.State -eq 'Info' -and $v.StateText -eq 'No answer') 'No answer is not a verdict.'

    # 3. Rows.
    $open=[pscustomobject]@{Name='Airport Free WiFi';Wifi=$true;Open=$true;Authentication='Open';Category='Public';Online=$true}
    $r=@(New-YumVpnRows -Place $open -Tunnels @())
    $net=@($r | Where-Object { $_.Name -eq 'This network' })[0]; $see=@($r | Where-Object { $_.Name -eq 'What websites see' })[0]
    Assert-That ($net.State -eq 'Warning' -and $net.StateText -eq 'Open Wi-Fi') 'Open Wi-Fi without VPN is flagged.'
    Assert-That ($see.Action -eq 'vpncheck' -and $see.StateText -eq 'Not checked') 'Connection check waits for the button.'
    $r2=@(New-YumVpnRows -Place $open -Tunnels @('ProtonVPN Tunnel') -Conn $vpn -HomeOrgs @('Home ISP Inc'))
    Assert-That (@($r2 | Where-Object { $_.Name -eq 'This network' })[0].State -eq 'Good') 'Open Wi-Fi with VPN on is fine.'
    Assert-That (@($r2 | Where-Object { $_.Name -eq 'What websites see' })[0].StateText -eq 'Protected') 'Checked row shows the verdict.'

    # 4. State file round trip.
    Save-YumVpnState -State ([pscustomobject]@{HomeOrgs=@('Home ISP Inc');WarnedWifi=@('Airport Free WiFi')})
    $s=Get-YumVpnState; Assert-That (@($s.HomeOrgs) -contains 'Home ISP Inc' -and @($s.WarnedWifi) -contains 'Airport Free WiFi') 'VPN state saved.'

    # 5. Live, read-only.
    $pl=Get-YumNetworkPlace; $t=@(Get-YumVpnTunnels); $a=Get-YumVpnApp
    Assert-That ($null -ne $pl) 'Network read.'

    # 6. Wiring.
    $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
    Assert-That ($sp -match "'vpncheck'" -and $sp -match "'vpnapp'" -and $sp -match 'function Invoke-YumOpenWifiWatch') 'Security page wired.'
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
    Assert-That ($sp -match "'speedtest'" -and $sp -match "State\['Speed'\]" -and [IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')) -match 'x:Name="HeroSpeed"') 'Speed test wired into the VPN page.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ("VpnTest passed. Network: {0}, {1}; VPN tunnels up: {2}; VPN app: {3}." -f $(if($pl.Wifi){'Wi-Fi'}else{'wired/other'}),$(if($pl.Open){'open'}else{'password'}),$t.Count,$(if($a){$a.Name}else{'none'}))
