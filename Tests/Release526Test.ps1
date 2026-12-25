#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.26.0: DNS speed test and switch - read-only test, only valid addresses reach the elevated script, never a VPN
# adapter, Undo restores what was there.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\Security.ps1','Core\Vpn.ps1','Core\Dns.ps1'){ . (Join-Path $repoRoot $m) }

Assert-That ((Test-YumIpAddress '1.1.1.1') -and (Test-YumIpAddress '2606:4700:4700::1111') -and -not (Test-YumIpAddress '1.1.1.1; rm') -and -not (Test-YumIpAddress 'evil.example')) 'Only real IP addresses count.'
Assert-That ((Measure-YumDnsServer -Server 'not-an-ip') -eq -1) 'A bad server address is never queried.'
$s=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))   # 5.28.4 (#16): the fixed administrator helper
Assert-That ($s -match 'TryParse' -and $s -match 'ResetServerAddresses' -and $s -match 'Clear-DnsClientCache') 'The elevated script re-checks every address, can reset to automatic and clears the cache.'
$threw=$false; try{ $null=Start-YumDnsChange -Index 1 -Servers @('nope') }catch{ $threw=$true }
Assert-That $threw 'No change is started without a valid address.'

$ad=Get-YumDnsAdapter
if($ad){ Assert-That ([string]$ad.Description -notmatch '(?i)wireguard|wintun|tun|vpn|proton|mullvad') ('The adapter is a real network, not a VPN: {0}' -f $ad.Description) }

# The line, with a fake measurement: clearly faster -> offer it; same speed -> offer the malware-blocking one; Undo kept.
$choice=$script:YumDnsChoices
$fake={ param($curMs,$bestMs) [pscustomobject]@{Adapter=[pscustomobject]@{Index=7;Alias='Wi-Fi';Servers=@('192.168.1.1');Static=$false};Vpn=$false;Checked=(Get-Date);Results=@(
    [pscustomobject]@{Name='Google';Server='8.8.8.8';Ms=$bestMs;Current=$false;Choice=($choice | Where-Object Name -eq 'Google')}
    [pscustomobject]@{Name='Quad9 (blocks malware)';Server='9.9.9.9';Ms=($bestMs+2);Current=$false;Choice=($choice | Where-Object Primary -eq '9.9.9.9')}
    [pscustomobject]@{Name='Your router (192.168.1.1)';Server='192.168.1.1';Ms=$curMs;Current=$true;Choice=$null}) | Sort-Object Ms } }
$slow=New-YumDnsRow -Bench (& $fake 71 28)
Assert-That ($slow.State -eq 'Warning' -and $slow.Action -eq 'dnsset' -and $slow.ActionText -eq 'Use Google ›' -and $slow.Name -match '71 ms') ('Slow DNS: {0} / {1}' -f $slow.Name,$slow.ActionText)
$ok=New-YumDnsRow -Bench (& $fake 30 28)
Assert-That ($ok.State -eq 'Good' -and $ok.ActionText -eq 'Use Quad9 (blocks malware) ›') ('Fast DNS still offers malware blocking: {0}' -f $ok.ActionText)
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match "'dnstest'" -and $sp -match "'dnsset','dnsundo'" -and $sp -match 'Save-YumDnsUndo' -and $sp -match 'Undo the DNS change') 'Test, switch and Undo are wired on the Security page.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'Core\\Dns\.ps1') 'The DNS module is loaded.'
# 5.28.5: a second change that fails must not delete the record of your original DNS (only one it made itself).
$oldDir=$script:Yum.ConfigDirectory; $dd=Join-Path $env:TEMP ('yum-dns-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $dd | Out-Null
try{
    $script:Yum.ConfigDirectory=$dd
    $orig=[pscustomobject]@{Index=7;Alias='Wi-Fi';Static=$true;Servers=@('192.168.1.53')}
    Assert-That ([bool](Save-YumDnsUndo -Adapter $orig)) 'The first change makes the undo record.'
    Assert-That (-not [bool](Save-YumDnsUndo -Adapter ([pscustomobject]@{Index=7;Alias='Wi-Fi';Static=$true;Servers=@('8.8.8.8')}))) 'A later change does not make (or replace) it.'
    Assert-That (@((Get-YumDnsUndo).Servers) -contains '192.168.1.53') 'The original DNS is what Undo restores.'
    Assert-That ($sp -match "if\(-not \`$j\.Undo -and \`$j\['MadeUndo'\]\)\{ Clear-YumDnsUndo -Record \`$j\.Record \}") 'A failed change clears only a record it made.'
}finally{ $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $dd -Recurse -Force -ErrorAction SilentlyContinue }
# --- build and repo: version details, CI release, wording, funding
$vc=& (Join-Path $repoRoot 'Tools\New-VersionInfo.ps1') -Version '1.2.3'
try{ $vt=[IO.File]::ReadAllText($vc); Assert-That ($vt -match 'AssemblyVersion\("1\.2\.3\.0"\)' -and $vt -match 'AssemblyFileVersion\("1\.2\.3\.0"\)' -and $vt -match 'BMJ Software') 'Version details are generated from VERSION.' } finally { Remove-Item -LiteralPath $vc -Force -ErrorAction SilentlyContinue }
$threw=$false; try{ $null=& (Join-Path $repoRoot 'Tools\New-VersionInfo.ps1') -Version 'v1;x' }catch{ $threw=$true }; Assert-That $threw 'A malformed version is refused.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Launcher.ps1')) -match 'New-VersionInfo' -and [IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Release.ps1')) -match 'New-VersionInfo') 'Both exes are built with version details.'
foreach($cs in 'YumramLauncher.cs','YumramSetup.cs'){ $c=[IO.File]::ReadAllText((Join-Path $repoRoot "Launcher\$cs")); Assert-That ($c -match 'AssemblyProduct\("YUMRAM"\)' -and $c -match 'AssemblyCompany\("BMJ Software"\)' -and $c -notmatch 'AssemblyVersion') "$cs keeps the product name and no stale version." }
$wf=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\release.yml'))
Assert-That ($wf -match "tags: \['v\*'\]" -and $wf -match 'Run-AllTests' -and $wf -match 'Build-Release' -and $wf -match 'SHA256SUMS' -and $wf -match 'VERSION must match') 'The release workflow tests, builds and uploads on a version tag.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot '.github\FUNDING.yml')) -match 'paypal\.me/bmjsoftware' ) 'PayPal is a funding link.'
$sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Security.ps1'))
Assert-That ($sec -match 'never contacts or probes other computers' -and $sec -match 'SMBv1\) on this PC') 'Network lines are framed as local checks of this PC.'
Write-Host 'Release526Test passed (DNS test, safe switch, Undo).'
