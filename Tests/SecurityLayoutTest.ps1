#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.7 (user: "security tab looks unprofessional", "maybe two tabs one for security one for vpn"): Security has a status
# banner, area cards and folded scanner settings; the VPN has its own page; repeated Guard alerts are grouped.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

# --- both pages load, with every control their code binds
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml'))
$vx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Vpn.xaml'))
foreach($n in 'HeroIcon','SumState','SumFix','SumClamRun','ScanSettings','ClamOptionsCard','AreaProtection','AreaThreats','AreaPrivacy','AreaBrowsers','ListTitle','ShowAll','Sections','ClamQuick','ClamOptions'){ Assert-That ($sx -match ('x:Name="{0}"' -f $n)) "Security page has $n." }
foreach($n in 'HeroIcon','SumState','SumFix','HeroAct','HeroCheck','Items','Act','Act2','Details'){ Assert-That ($vx -match ('x:Name="{0}"' -f $n)) "VPN page has $n." }
Assert-That ($sx -notmatch 'Tag="Network"') 'Security has no Network section any more (the VPN page has it).'
foreach($f in 'Security.xaml','Vpn.xaml'){ [xml]$x=Read-YumXamlText -Path (Join-Path $repoRoot "UI\Xaml\$f"); $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x)); Assert-That ($null -ne $w) "$f loads."; $w.Close() }
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')); $sh=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
Assert-That ($mw -match 'x:Name="Vpn"' -and $sh -match "'Vpn'\{Show-YumVpn\}" -and $sh -match "Open-YumPage -Key 'Vpn'" -and $sh -match "YumPersistentPages=@\([^)]*'Vpn'") 'The VPN page has its sidebar button and keeps working in the background.'

# --- which rows go where
$vpnRow=New-YumSecurityRow 'Network' 'VPN tunnel: Japan - Proton VPN free' 'Info' 'x' -Action 'wgconnect'
Assert-That ((Get-YumVpnRowGroup $vpnRow) -eq 'Your VPN') 'Tunnels are under Your VPN.'
Assert-That ((Get-YumVpnRowGroup (New-YumSecurityRow 'Network' 'This network' 'Good' 'x')) -eq 'Network') 'This network is under Network.'
Assert-That ((Get-YumVpnRowGroup (New-YumSecurityRow 'Network' 'Connect on open Wi-Fi' 'Info' 'x' -Action 'wgauto')) -eq 'Settings') 'Auto-connect is a setting.'
Assert-That ((Get-YumSecuritySection (New-YumSecurityRow 'Network' 'Remote Desktop' 'Warning' 'x')) -eq 'Protection') 'Remote Desktop and open ports count as Protection.'

# --- the Security list leaves the VPN out and filters by area
$ui=@{Items=(New-Object System.Windows.Controls.ListView);SumState=(New-Object System.Windows.Controls.TextBlock);SumFix=(New-Object System.Windows.Controls.TextBlock);HeroIcon=(New-Object System.Windows.Controls.TextBlock);Details=(New-Object System.Windows.Controls.TextBlock)}
$st=@{Mode='Security';Ui=$ui;Checks=@((New-YumSecurityRow 'Protection' 'Firewall' 'Good' 'On'),(New-YumSecurityRow 'Network' 'VPN' 'Info' 'No VPN installed.'),(New-YumSecurityRow 'Protection' 'Antivirus' 'Bad' 'Off'));Guard=@();Exposure=@();Threats=@();Ext=@();ClamFound=@();Quarantine=@();Privacy=@();Net=@($vpnRow);Wg=@($vpnRow);Dns=@();ThreatDone=$true;Busy=$false;Message=''}
Update-YumSecurityList -State $st
$names=@($ui.Items.ItemsSource | ForEach-Object { $_.Name })
Assert-That ($names -notcontains 'VPN' -and $names -notcontains $vpnRow.Name) 'Security shows no VPN lines.'
Assert-That ($names[0] -eq 'Antivirus') 'Problems come first.'
Assert-That ($ui.SumState.Text -eq 'Your PC needs attention') ('A protection gap is the headline (got "{0}").' -f $ui.SumState.Text)

# --- the VPN page: groups in order, the banner says connected or not
$vui=@{Items=(New-Object System.Windows.Controls.ListView);SumState=(New-Object System.Windows.Controls.TextBlock);SumFix=(New-Object System.Windows.Controls.TextBlock);HeroIcon=(New-Object System.Windows.Controls.TextBlock);Details=(New-Object System.Windows.Controls.TextBlock);HeroAct=(New-Object System.Windows.Controls.Button)}
$on=New-YumSecurityRow 'Network' 'VPN tunnel: Netherlands - Proton VPN free' 'Good' 'Connected' -Action 'wgdisconnect'
$vst=@{Mode='Vpn';Ui=$vui;Wg=@((New-YumSecurityRow 'Network' 'Connect on open Wi-Fi' 'Info' 'x' -Action 'wgauto'),$on);VpnApp=@((New-YumSecurityRow 'Network' 'VPN' 'Info' 'Not connected.' -Action 'openvpn' -ActionText 'Open YUMRAM VPN ›'));Net=@((New-YumSecurityRow 'Network' 'This network' 'Good' 'x'));Dns=@();Jobs=0;Busy=$false;Message=''}
Update-YumSecurityList -State $vst
$g=@($vui.Items.ItemsSource | ForEach-Object { $_.Group })
Assert-That (($g -join ',') -eq 'Your VPN,Network,Settings') ('VPN groups in order (got {0}); the "Open YUMRAM VPN" pointer is left out on the VPN page itself.' -f ($g -join ','))
Assert-That ($vui.SumState.Text -eq 'Connected - Netherlands - Proton VPN free' -and [string]$vui.HeroAct.Content -eq 'Disconnect') ('The banner shows the connected tunnel (got "{0}").' -f $vui.SumState.Text)
# 5.28.5: on, but the server stopped answering (Get-YumTunnelLiveness: Warning) - never "Connected"; 5.28.9 (#60): one button reconnects.
$dead=New-YumSecurityRow 'Network' 'VPN tunnel: Netherlands - Proton VPN free' 'Warning' 'On, but the VPN server last answered at 10:02.' -Action 'wgdisconnect'
$vst.Wg=@((New-YumSecurityRow 'Network' 'Connect on open Wi-Fi' 'Info' 'x' -Action 'wgauto'),$dead)
Update-YumSecurityList -State $vst
Assert-That ($vui.SumState.Text -eq 'VPN not working' -and [string]$vui.HeroAct.Content -eq 'Reconnect' -and $vui.HeroAct.Tag -eq $dead -and [string]$vst['HeroAction'] -eq 'wgreconnect') ('A tunnel that stopped answering is not shown as connected (got "{0}").' -f $vui.SumState.Text)
$vst.Wg=@((New-YumSecurityRow 'Network' 'Connect on open Wi-Fi' 'Info' 'x' -Action 'wgauto'),$on)

# --- Guard: one line per file, at most 5 files, older alerts folded into one line
$script:Yum.GuardAlerts.Clear()
$now=Get-Date
for($i=0;$i -lt 8;$i++){ [void]$script:Yum.GuardAlerts.Add([pscustomobject]@{Id="a$i";Name="app$i.exe";Path="C:\Users\x\AppData\Local\Temp\app$i.exe";Why='not signed, runs from Temp';Severity='Medium';Time=$now.AddMinutes(-$i);ProcessId=999999;Source='';Sha256='00';Shown=$true}) }
for($i=0;$i -lt 3;$i++){ [void]$script:Yum.GuardAlerts.Add([pscustomobject]@{Id="r$i";Name='app0.exe';Path='C:\Users\x\AppData\Local\Temp\app0.exe';Why='not signed, runs from Temp';Severity='Medium';Time=$now.AddMinutes(-20-$i);ProcessId=999999;Source='';Sha256='00';Shown=$true}) }
$rows=@(ConvertTo-YumGuardRows)
$alertRows=@($rows | Where-Object { $_.Action -eq 'guardstop' })
$fold=@($rows | Where-Object { $_.Action -eq 'guarddismiss' })
Assert-That ($alertRows.Count -eq 5) ('Five newest files are listed (got {0}).' -f $alertRows.Count)
Assert-That ($alertRows[0].Name -eq 'Guard: app0.exe' -and $alertRows[0].Text -match '\(4 times\)') 'The same file started again is one line with a count.'
Assert-That (@($alertRows[0].Data.AllIds).Count -eq 4) 'That line clears all of its alerts.'
Assert-That ($fold.Count -eq 1 -and @($fold[0].Data.Ids).Count -eq 3 -and $fold[0].Name -eq 'Guard: 3 older alerts') 'Older alerts fold into one line.'
Remove-YumGuardAlertRow $alertRows[0].Data
Assert-That (@(Get-YumGuardAlerts | Where-Object { $_.Path -like '*app0.exe' }).Count -eq 0) 'Stopping or allowing a grouped line removes every alert of that file.'
$script:Yum.GuardAlerts.Clear()

# --- a VPN add that fails is reported, and a good one is not stopped by a stray "catch" (5.27.7 regression)
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match 'try\{ \$add=Start-YumWireGuardAdd -Path \$Path( -Text \$Text)? \}catch\{') 'Adding a VPN config keeps its error handling.'
Assert-That ($sp -notmatch '\)\{ \$add\.Label=[^\r\n]*\}catch\{') 'No stray catch after the country label.'

Write-Host 'SecurityLayoutTest passed.'
