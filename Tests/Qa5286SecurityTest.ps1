#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.6 (GitHub #38, QA sweep of Security and VPN):
#  - open Wi-Fi: the network is the real one (not the VPN's own adapter), a VPN turned off stays off on that network,
#    a failed auto-connect tries once more and then stops; the work runs off the window thread;
#  - Simple view's "links" buttons do something; the Ransomware guard line reaches the page; a low-risk find is not red;
#  - Tailscale / ZeroTier are a private network, not "Protected by your VPN app";
#  - quarantine and VirusTotal hash / move in the background; VirusTotal finds the file that holds a zip find;
#  - one sideloaded extension counts once; "Programs that accept connections" right both ways;
#  - plain-word errors; the real button name; screen-reader names on the VPN page.
# No network, no real VPN, nothing on this PC changes.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
function Get-FunctionText([string]$Text,[string]$Name){ $i=$Text.IndexOf("function $Name {"); if($i -lt 0){ throw "missing $Name" }; $j=$Text.IndexOf("`nfunction ",$i+10); if($j -lt 0){ $j=$Text.Length }; return $Text.Substring($i,$j-$i) }

# 1. Plain-word errors.
$net=$null; try{ throw (New-Object Net.WebException('The remote name could not be resolved: ''github.com''')) }catch{ $net=$_ }
Assert-That ((ConvertTo-YumPlainError $net) -eq 'Couldn''t reach the internet. Check your connection and try again.') 'A network error is one plain sentence.'
$wc=$null; try{ throw (New-Object Management.Automation.MethodInvocationException('Exception calling "DownloadString" with "1" argument(s): "Unable to connect to the remote server"',(New-Object Net.WebException('Unable to connect to the remote server')))) }catch{ $wc=$_ }
Assert-That ($null -ne $wc -and [string]$wc.Exception.Message -match 'Exception calling' -and (ConvertTo-YumPlainError $wc) -match '^Couldn''t reach the internet') ('"Exception calling DownloadString" becomes plain words: {0}' -f (ConvertTo-YumPlainError $wc))
$own=$null; try{ throw 'The download does not match its published SHA-256 - not installed.' }catch{ $own=$_ }
Assert-That ((ConvertTo-YumPlainError $own) -eq 'The download does not match its published SHA-256 - not installed.') 'YUMRAM''s own message passes through.'
Assert-That ((ConvertTo-YumPlainError (New-Object Net.WebException('The remote server returned an error: (404) Not Found.'))) -match 'Try again later') 'A missing file on the server is plain words.'
Assert-That ((Get-YumTryAgainText 'Couldn''t reach the internet. Check your connection and try again.') -notmatch '(?i)try again.*try again') 'The advice is said once.'
Assert-That ((Get-YumTryAgainText '') -match 'No answer came back') 'No answer is said plainly.'
$cl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\ClamAv.ps1')); $vp=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Vpn.ps1'))
Assert-That ((Get-FunctionText $cl 'Update-YumThreatDb') -match 'ConvertTo-YumPlainError \$_' -and (Get-FunctionText $vp 'Get-YumPublicConnection') -match 'ConvertTo-YumPlainError' -and (Get-FunctionText $vp 'Measure-YumInternetSpeed') -match 'ConvertTo-YumPlainError') 'Threat database update, connection check and speed test use plain words.'
Assert-That (@([regex]::Matches($sp,'Error=\(ConvertTo-YumPlainError \$_\)')).Count -eq 3) 'Free VPN setup, repair and upgrade use plain words.'
$rg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.ps1'))
Assert-That ($rg -notmatch 'System scan' -and $rg -match 'Scan a folder') 'The ransomware guard names the real button.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml')) -match 'x:Name="ClamFolder" Content="Scan a folder') 'That button exists.'

# 2. Tailscale / ZeroTier: a private network, not a VPN.
Assert-That ((Get-YumVpnAdapterKind -Text 'Tailscale Tailscale Tunnel') -eq 'Private' -and (Get-YumVpnAdapterKind -Text 'ZeroTier One [abc] ZeroTier Virtual Port') -eq 'Private') 'Tailscale and ZeroTier are private networks.'
Assert-That ((Get-YumVpnAdapterKind -Text 'Mullvad WireGuard Tunnel') -eq 'Vpn' -and (Get-YumVpnAdapterKind -Text 'Wi-Fi Intel Wireless') -eq '') 'A real VPN is a VPN; Wi-Fi is neither.'
Assert-That ((Get-YumVpnAdapterKind -Text 'YUMRAM Netherlands YUMRAM') -eq 'Vpn') 'YUMRAM''s own VPN adapter counts as a VPN (QA #45).'
$ts=@(Get-YumVpnStatus -Adapters @([pscustomobject]@{Name='Tailscale';Description='Tailscale Tunnel';Type='Unknown'}) -Programs @())
Assert-That ($ts.Count -eq 1 -and $ts[0].State -eq 'Info' -and $ts[0].Text -match 'private network' -and $ts[0].Text -match 'does not go through it' -and $ts[0].StateText -eq 'Private network') ('Tailscale alone is an Info line: {0} / {1}' -f $ts[0].State,$ts[0].Text)
$pv=@(Get-YumVpnStatus -Adapters @([pscustomobject]@{Name='Tailscale';Description='Tailscale Tunnel';Type='Unknown'},[pscustomobject]@{Name='Mullvad';Description='Mullvad Tunnel';Type='Unknown'}) -Programs @())
Assert-That ($pv[0].State -eq 'Good' -and $pv[0].Text -match 'Mullvad' -and $pv[0].Text -notmatch 'Tailscale') 'A real VPN next to Tailscale is the connected one.'
Assert-That ((Get-FunctionText $vp 'Get-YumVpnTunnels') -match '\(tailscale\|zerotier\)') 'Get-YumVpnTunnels skips private networks.'
$hero=Get-FunctionText $sp 'Update-YumVpnHero'
Assert-That ($hero -match "\`$_.State -eq 'Good'") 'Only a Good (connected) app line says "Protected by your VPN app".'

# 3. Open Wi-Fi: the real network, a hold, a back-off - off the window thread.
$wifi=[pscustomobject]@{Id='{W1}';Name='Wi-Fi';Description='Intel Wi-Fi 6';Type='Wireless80211';Addresses=@('192.168.1.20');Gateways=@('192.168.1.1')}
$tun=[pscustomobject]@{Id='{T1}';Name='yum-warp';Description='YUMRAM Tunnel';Type='Unknown';Addresses=@('172.16.0.2');Gateways=@()}
$wg=[pscustomobject]@{Id='{T2}';Name='wg0';Description='WireGuard Tunnel';Type='Unknown';Addresses=@('10.2.0.2');Gateways=@()}
$s1=Get-YumRealNetworkSig -Adapters @($wifi); $s2=Get-YumRealNetworkSig -Adapters @($wifi,$tun,$wg)
Assert-That ($s1 -and $s1 -eq $s2) ('Turning the VPN on or off is not a new network: "{0}" vs "{1}"' -f $s1,$s2)
$other=[pscustomobject]@{Id='{W1}';Name='Wi-Fi';Description='Intel Wi-Fi 6';Type='Wireless80211';Addresses=@('10.0.0.33');Gateways=@('10.0.0.1')}
$s3=Get-YumRealNetworkSig -Adapters @($other,$tun)
Assert-That ($s3 -ne $s1) 'Another Wi-Fi is a new network.'
Assert-That ((Get-YumRealNetworkSig) -is [string]) 'The live signature reads (no error).'
$script:Yum['VpnAutoHold']=$null; $script:Yum['VpnAutoFail']=$null
Set-YumVpnAutoHold -Why 'off' -Sig $s1
Assert-That (Test-YumVpnAutoHeld -Sig $s1) 'Turned off by you: auto-connect leaves this network alone.'
Assert-That (-not (Test-YumVpnAutoHeld -Sig $s3) -and $null -eq $script:Yum['VpnAutoHold']) 'Another network: auto-connect works again.'
$now=Get-Date
$f1=Register-YumVpnAutoFailure -Sig $s1 -Now $now
Assert-That ($f1.Count -eq 1 -and -not $f1.GiveUp -and -not (Test-YumVpnAutoHeld -Sig $s1)) 'First failure: one more try later.'
Assert-That (-not (Test-YumVpnAutoRetryDue -Sig $s1 -Now $now.AddSeconds(30))) 'Not again 30 s later (no loop).'
Assert-That ((Test-YumVpnAutoRetryDue -Sig $s1 -Now $now.AddMinutes(3)) -and -not (Test-YumVpnAutoRetryDue -Sig $s1 -Now $now.AddMinutes(4))) 'The one more try is due once.'
$f2=Register-YumVpnAutoFailure -Sig $s1 -Now $now.AddMinutes(3)
Assert-That ($f2.GiveUp -and (Test-YumVpnAutoHeld -Sig $s1) -and -not (Test-YumVpnAutoRetryDue -Sig $s1 -Now $now.AddHours(1))) 'Second failure: it stops on this network.'
Clear-YumVpnAutoHold
Assert-That (-not (Test-YumVpnAutoHeld -Sig $s1)) 'Switching auto-connect on again clears it.'
$ww=Get-FunctionText $sp 'Invoke-YumOpenWifiWatch'
$w=$ww.IndexOf('-Work {'); $before=$ww.Substring(0,$w)
Assert-That ($w -gt 0 -and $before -notmatch 'Invoke-YumWireGuardAutoConnect|Set-YumWireGuardTunnelState|Wait-YumWireGuardTraffic|Get-YumNetworkPlace') 'The open-Wi-Fi look never connects or waits on the window thread.'
Assert-That ($ww -match 'Get-YumRealNetworkSig' -and $ww -notmatch 'GetAllNetworkInterfaces' -and $ww -match 'Test-YumVpnAutoHeld' -and $ww -match 'Test-YumVpnAutoRetryDue') 'The watch uses the real network, the hold and the back-off.'
$cw=Get-FunctionText $sp 'Complete-YumOpenWifiWatch'
Assert-That ($cw -match 'Register-YumVpnAutoFailure' -and @([regex]::Matches($cw,'Show-YumTrayNotice')).Count -eq 4) 'Notices: connected, gave up (once), a game holds the VPN back (5.29.3, Q-107), open Wi-Fi warning - nothing on the first failure.'
$con=$sp.Substring($sp.IndexOf("{ `$_ -in 'wgconnect','wgdisconnect' } {")); $con=$con.Substring(0,$con.IndexOf("'wgremove'"))
Assert-That ($con -match "if\(-not \`$c\)\{ Set-YumVpnAutoHold -Why 'off' \}" -and $con -match "Set-YumVpnAutoHold -Why 'failed'") 'Turning off by hand, or a server that did not answer, holds this network.'
Assert-That ((Get-FunctionText $sp 'Invoke-YumSecurityAction') -match 'Clear-YumVpnAutoHold' -and $sp -match 'if\(\$s\.IsChecked\)\{ Clear-YumVpnAutoHold') 'Switching auto-connect on clears the hold.'

# 4. 5.28.7 (user: "do it itself ... not rely on other programs"): the Antivirus and VPN rows offer YUMRAM's own
#    protection and VPN; no other products or their websites; every row button has a handler.
$act=Get-FunctionText $sp 'Invoke-YumSecurityAction'
foreach($k in 'guardon','openvpn','ownquick'){ Assert-That ($act -match ("'{0}' \{{" -f $k)) ("The '{0}' button does something." -f $k) }
Assert-That ($act -notmatch "'links'" -and $sp -notmatch 'Show-YumSecurityLinksMenu|Get-YumSecurityLinkItems|ui\.Links') 'No website list or menu of other products.'
$secText=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Security.ps1'))
Assert-That ($secText -notmatch '(?i)bitdefender\.com|protonvpn\.com|mullvad\.net/download|emsisoft\.com|eset\.com|malwarebytes\.com|windscribe\.com|wireguard\.com/install' -and $secText -notmatch 'YumSecurityLinks') 'Security offers no other product''s download page.'
Assert-That ($sp -notmatch '(?i)second-opinion') 'No "second-opinion scanners" button or advice.'
$keepG=$script:Yum.Config['GuardEnabled']; $keepF=$script:Yum.Config['GuardFiles']
try{
    $script:Yum.Config['GuardEnabled']=$true; $script:Yum.Config['GuardFiles']=$true
    $avOn=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ($avOn.Text -match 'YUMRAM''s own antivirus' -and $avOn.State -in 'Good','Warning' -and -not [string]$avOn.Action) ('With YUMRAM protection on, the Antivirus row counts it: {0}' -f $avOn.Text)
    $script:Yum.Config['GuardFiles']=$false
    $avOff=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ($avOff.State -in 'Warning','Bad' -and [string]$avOff.Action -eq 'guardon' -and [string]$avOff.ActionText -eq 'Turn on YUMRAM protection') ('With it off, the row has one button that turns it on: {0} / {1}' -f $avOff.State,$avOff.ActionText)
    Assert-That ([string]$avOff.Advice -notmatch '(?i)bitdefender|avast|kaspersky') 'The advice names no other antivirus.'
    # QA #45: the text says which part is off.
    Assert-That ([string]$avOff.Text -match 'does not check new files as they arrive' -and $avOff.State -ne 'Bad') ('Only new-file checks off is named and not "no antivirus": {0}' -f $avOff.Text)
    $script:Yum.Config['GuardFiles']=$true; $script:Yum.Config['GuardEnabled']=$false
    $avP=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ([string]$avP.Text -match 'real-time protection is off' -and [string]$avP.Text -notmatch 'programs as they start' -and [string]$avP.Action -eq 'guardon') ('The master switch off (files still ticked) is fully off: {0}' -f $avP.Text)
    $script:Yum.Config['GuardFiles']=$false
    $avB=@(Get-YumSecurityChecks | Where-Object { $_.Name -eq 'Antivirus' })[0]
    Assert-That ([string]$avB.Text -match 'real-time protection is off') ('Both off says so: {0}' -f $avB.Text)
} finally { $script:Yum.Config['GuardEnabled']=$keepG; $script:Yum.Config['GuardFiles']=$keepF }
$none=@(Get-YumVpnStatus -Adapters @() -Programs @())[0]
Assert-That ($none.Text -eq 'Not connected.' -and $none.Action -eq 'openvpn' -and $none.ActionText -eq 'Open YUMRAM VPN ›') 'No VPN connected: the button opens YUMRAM''s own VPN.'
$other=@(Get-YumVpnStatus -Adapters @() -Programs @([pscustomobject]@{Name='Proton VPN';DisplayIcon='';InstallLocation=''}))[0]
Assert-That ($other.Text -match 'Proton VPN is installed too' -and $other.Action -eq 'openvpn' -and $other.Advice -notmatch '(?i)mullvad|proton') 'Another VPN app is mentioned, not opened or recommended.'
Assert-That ($sp -match "\`$st\['ClickButton'\]=\`$b; Invoke-YumSecurityAction") 'A card button tells the action which button was pressed.'

# 5. Ransomware guard line, banner.
$job=Get-FunctionText $sp 'Start-YumSecurityJob'
Assert-That ($job -match "'Core\\RansomGuard\.ps1'") 'Security background jobs load Core\RansomGuard.ps1.'
$rows=@(Get-YumSecurityChecks)
Assert-That (@($rows | Where-Object { $_.Name -eq 'Ransomware guard' }).Count -eq 1) 'The Ransomware guard line is made.'
$ps=[powershell]::Create()
try{
    [void]$ps.AddScript({ param($Root,$Y) foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\Defender.ps1','Core\Vpn.ps1','Core\WireGuard.ps1','Core\YumVpn.ps1','Core\ClamAv.ps1','Core\Dns.ps1','Core\VirusTotal.ps1','Core\RansomGuard.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; [bool](Get-Command Test-YumRansomGuardOn -ErrorAction SilentlyContinue) }).AddArgument($repoRoot).AddArgument($script:Yum)
    Assert-That ([bool](@($ps.Invoke())[-1])) 'With that list the background job has Test-YumRansomGuardOn.'
} finally { $ps.Dispose() }
$ul=Get-FunctionText $sp 'Update-YumSecurityList'
Assert-That ($ul -match "\`$found=@\(\`$State\.Threats \| Where-Object \{ \`$_\.State -in 'Bad','Warning' \}\)" -and $ul -match 'found nothing urgent') 'A low-risk find does not make the banner red; it is named as low risk.'

# 6. Quarantine and VirusTotal off the window thread; a find inside a zip.
foreach($k in "'quarantine'","'virustotal'","'guardstop'"){
    $i=$act.IndexOf("            $k {"); Assert-That ($i -gt 0) "Action $k is there."
    $blk=$act.Substring($i); $blk=$blk.Substring(0,$blk.IndexOf("`n            '",20))
    $w=$blk.IndexOf('-Work {'); $pre=$blk.Substring(0,[math]::Max(0,$w))
    Assert-That ($blk -match 'Start-YumFileWork' -and $w -gt 0 -and $pre -notmatch 'Move-YumToQuarantine|Get-FileHash') "$k reads and moves the file in the background."
}
$fw=Get-FunctionText $sp 'Start-YumFileWork'
Assert-That ($fw -match "-More 'Core\\TypeCache\.ps1','Core\\YumScan\.ps1'" -and $fw -match 'IsEnabled=\$false' -and $fw -match "FileBusy") 'The background move loads the scan engine; the pressed button shows it is working; one at a time.'
Assert-That ($act -match 'Get-YumScanFindHost -Path \$find') 'VirusTotal looks up the file that holds a zip / stream find.'
Assert-That ((Get-YumFindFileName 'C:\d\a.zip>in\b.exe') -eq 'b.exe' -and (Get-YumFindFileName 'C:\d\x.exe') -eq 'x.exe') 'A find inside a zip is named without an error.'
$vt=Get-FunctionText $sp 'Start-YumVirusTotalCheck'
Assert-That ($vt -notmatch 'GetFileName') 'The VirusTotal check never calls GetFileName on a zip find path.'
$tmp=Join-Path $env:TEMP ('yum-qa5286-'+[guid]::NewGuid().ToString('N'))
try{
    New-Item -ItemType Directory -Path $tmp | Out-Null
    $z=Join-Path $tmp 'a.zip'; [IO.File]::WriteAllText($z,'not really a zip')
    $h=Get-YumScanFindHost -Path ($z+'>in\b.exe')
    Assert-That ($h -eq $z -and [IO.File]::Exists($h)) 'The zip is found for a find inside it (it used to say "not there any more").'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $tmp){ try{ [IO.Directory]::Delete($tmp,$true) }catch{} } }

# 7. One sideloaded extension counts once.
$x=@([pscustomobject]@{Browser='Chrome';Profile='Default';Id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';Name='Store one';Version='1';FromStore=$true;Path='C:\x\a'},[pscustomobject]@{Browser='Chrome';Profile='Default';Id='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';Name='Side one';Version='1';FromStore=$false;Path='C:\x\b'})
$er=@(ConvertTo-YumExtensionRows -Extensions $x -BadIds (New-Object 'System.Collections.Generic.HashSet[string]'))
Assert-That (@($er | Where-Object { $_.State -in 'Bad','Warning' }).Count -eq 1 -and $er[0].State -eq 'Info' -and $er[0].StateText -eq '1 not from store') 'One sideloaded extension: one line to look at, the summary is Info.'

# 8. Programs that accept connections.
$none=@(Get-YumNetworkExposureRows -Listeners @())
Assert-That ($none.Count -eq 1 -and $none[0].State -eq 'Good') 'No program listening: the Good line shows (it was $null before).'
$noPath=@(Get-YumNetworkExposureRows -Listeners @([pscustomobject]@{LocalAddress='0.0.0.0';LocalPort=5555;OwningProcess=999999}))
Assert-That ($noPath.Count -eq 1 -and $noPath[0].State -eq 'Info' -and $noPath[0].Advice -notmatch 'temporary or download folder') 'A program whose path is not readable is not called "from a temporary folder".'
$exp=Get-YumNetworkExposure -Listeners @()
Assert-That ($null -ne $exp -and @($exp).Count -eq 0) 'An empty list is an empty list, not "could not read".'

# 9. Screen-reader names on the VPN page.
$vx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
Assert-That ($vx -match 'x:Name="BigPower" AutomationProperties\.Name="[^"]+"' -and $vx -match 'x:Name="Place" AutomationProperties\.Name="[^"]+"') 'The big Connect button and the Location picker have names.'
Assert-That ((Get-FunctionText $sp 'Update-YumVpnSimple') -match 'AutomationProperties\]::SetName\(\$ui\.BigPower') 'The big button''s name follows what it does.'

'Qa5286SecurityTest passed'
