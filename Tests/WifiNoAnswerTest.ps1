#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 233): on Wi-Fi, when Windows gives no answer about the network, the row "This network" says "Not checked".
# It never says "wired" or "Good" then. Made-up text only; nothing is asked of Windows here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# what Windows prints about the Wi-Fi adapter: with a password, open, and in another language
$withPassword=@('    Name                   : Wi-Fi','    State                  : connected','    SSID                   : Example Home','    Authentication         : WPA2-Personal')
$openWifi=@('    Name                   : Wi-Fi','    State                  : connected','    SSID                   : Example Cafe','    Authentication         : Open')
$otherLanguage=@('    Name                   : WLAN','    Status                 : Verbunden','    SSID                   : Beispiel Cafe','    Authentifizierung      : Offen')
function New-Place($Lines,[bool]$Adapter,[string]$Name,[bool]$Online=$true){
    $w=ConvertFrom-YumWlanInterfaces -Lines $Lines
    $none=Test-YumWifiNoAnswer -Wlan $w -WifiAdapterUp $Adapter
    [pscustomobject]@{Name=$(if($w.Connected -and $w.Ssid){$w.Ssid}else{$Name});Wifi=[bool]$w.Connected;Open=($w.Connected -and $w.Authentication -match '^(?i)open$');Authentication=[string]$w.Authentication;Category='Private';Online=$Online;NoAnswer=$none}
}
function Get-Net($Place,[string[]]$Tunnels=@(),[string]$Reach=''){ @(New-YumVpnRows -Place $Place -Tunnels $Tunnels -Reach $Reach | Where-Object { $_.Name -eq 'This network' }) }

# 1. an answer with a password: as today
$p=New-Place $withPassword $true ''
Assert-That (-not $p.NoAnswer -and $p.Wifi -and -not $p.Open) 'A Wi-Fi with a password is read as one.'
$r=@(Get-Net $p)
Assert-That ($r.Count -eq 1 -and $r[0].State -eq 'Good' -and $r[0].Text -eq 'Example Home: Wi-Fi with a password') ('With a password the row is as before. Got: {0}' -f $r[0].Text)
Assert-That ((Get-YumOpenWifiSwitchNote -Rows $r -On $true) -eq '') 'No line under the switch when Windows answered.'

# 2. an answer without a password: the warning, as today
$p=New-Place $openWifi $true ''
$r=@(Get-Net $p)
Assert-That ($p.Open -and -not $p.NoAnswer -and $r[0].State -eq 'Warning' -and $r[0].StateText -eq 'Open Wi-Fi') 'An open Wi-Fi is still the warning.'
Assert-That ((Get-YumOpenWifiSwitchNote -Rows $r -On $true) -eq '') 'No line under the switch on an open Wi-Fi that Windows named.'

# 3. no answer (Windows in another language): "Not checked", neither green nor yellow
$p=New-Place $otherLanguage $true 'Beispiel Cafe'
Assert-That ($p.NoAnswer -and -not $p.Wifi -and -not $p.Open) 'Text in another language gives no answer, and the place says so.'
$r=@(Get-Net $p)
Assert-That ($r.Count -eq 1) 'There is one row for this network.'
Assert-That ($r[0].State -eq 'Info' -and $r[0].StateText -eq 'Not checked') ('The state is "Not checked". Got: {0} / {1}' -f $r[0].State,$r[0].StateText)
Assert-That ($r[0].Text -eq 'Beispiel Cafe: Wi-Fi. Windows did not tell YUMRAM whether it has a password.') ('The row says what is not known. Got: {0}' -f $r[0].Text)
Assert-That ($r[0].Advice -eq 'If you joined it without a password, connect your VPN.') 'The advice says what to do.'
Assert-That ([bool]$r[0].NotMade -and -not [string]$r[0].Action) 'It counts as a check that gave no answer, and has no button.'
Assert-That ((Get-YumOpenWifiSwitchNote -Rows $r -On $true) -eq 'YUMRAM can''t tell on this Wi-Fi, so it won''t connect by itself here.') 'Under the switch, while it is on: YUMRAM won''t connect by itself here.'
Assert-That ((Get-YumOpenWifiSwitchNote -Rows $r -On $false) -eq '') 'With the switch off there is no line.'

# 4. the row never says "Good" or "wired" without an answer: with a VPN on, without a name, without internet yet
foreach($case in @(@{T=@('Example VPN');R='All';N='Beispiel Cafe';O=$true},@{T=@();R='';N='';O=$true},@{T=@('Example VPN');R='Part';N='';O=$false})){
    $p=New-Place $otherLanguage $true $case.N $case.O
    $r=@(Get-Net $p $case.T $case.R)
    Assert-That ($r.Count -eq 1 -and $r[0].State -ne 'Good' -and $r[0].StateText -eq 'Not checked' -and $r[0].Text -notmatch 'wired|Good') ('Without an answer the row is never "Good" or "wired". Got: {0}' -f $r[0].Text)
    if(-not $case.N){ Assert-That ($r[0].Text.StartsWith('This network: Wi-Fi.')) 'Without a name the row says "This network".' }
}

# 5. no Wi-Fi adapter connected: as today
$w=ConvertFrom-YumWlanInterfaces -Lines @()
Assert-That (-not (Test-YumWifiNoAnswer -Wlan $w -WifiAdapterUp $false)) 'Without a connected Wi-Fi adapter nothing is missing.'
Assert-That (-not (Test-YumWifiNoAnswer -Wlan (ConvertFrom-YumWlanInterfaces -Lines $withPassword) -WifiAdapterUp $true)) 'With an answer nothing is missing.'
Assert-That (Test-YumWifiNoAnswer -Wlan $null -WifiAdapterUp $true) 'A connected Wi-Fi adapter and nothing from Windows: no answer.'
$wired=[pscustomobject]@{Name='Network';Wifi=$false;Open=$false;Authentication='';Category='Private';Online=$true;NoAnswer=$false}
$r=@(Get-Net $wired)
Assert-That ($r[0].State -eq 'Good' -and $r[0].Text -eq 'Network: wired / other network') 'A wired network is as before.'
$old=[pscustomobject]@{Name='Network';Wifi=$false;Open=$false;Authentication='';Category='Private';Online=$true}
Assert-That (@(Get-Net $old)[0].Text -eq 'Network: wired / other network') 'A place without the new mark is read as before.'

# 6. the page: the line sits under the switch and is filled from the rows; the watcher does nothing without "open"
$xaml=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml')); $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')); $core=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Vpn.ps1'))
Assert-That ($xaml -match '(?s)x:Name="AutoOpenWifi".{0,500}</CheckBox>\s*<TextBlock x:Name="AutoOpenWifiNote" Visibility="Collapsed"') 'The line is right under the switch and hidden until it is needed.'
Assert-That ($page -match 'function Update-YumOpenWifiNote' -and $page -match 'Get-YumOpenWifiSwitchNote -Rows @\(\$State\[''Net''\]\) -On \(\[bool\]\$ui\.AutoOpenWifi\.IsChecked\)') 'The page fills the line from the rows and the switch.'
Assert-That (([regex]::Matches($page,'Update-YumOpenWifiNote -State')).Count -ge 2) 'The line is looked at again when the page is filled and when the switch is pressed.'
Assert-That ($page.Contains('if(-not $pl.Open){ return $o }')) 'The watcher connects nothing and shows no notice unless Windows said the Wi-Fi is open.'
Assert-That ($core -match "NoAnswer=\`$none\}" -and $core -match "Wireless80211' -and \`$_\.GetIPProperties\(\)\.GatewayAddresses\.Count") 'The place carries the mark, by the Health check''s rule.'

Write-Host 'WifiNoAnswerTest: PASS'
