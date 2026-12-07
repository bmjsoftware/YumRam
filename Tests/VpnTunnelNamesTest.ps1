#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.7: a VPN config is named after its country, taken from the file name only (never looked up online), and unknown
# codes never become a made-up country. 5.27.9: the free-country offer (Proton VPN) is gone.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig

Assert-That ((Get-YumVpnCountryName 'nl') -eq 'Netherlands' -and (Get-YumVpnCountryName 'ZZ') -eq '') 'Country names: any case, unknown codes give nothing.'

# --- country from the file name
$cases=[ordered]@{
    'YUMRAM-test-US-FREE-102.conf'='US'; 'wg-NL-FREE-7.conf'='NL'; 'JP-FREE#3.conf'='JP'; 'my-pc-sg-free-12.conf'='SG'
    'DE-45.conf'='DE'; 'Laptop-CH-NL-1.conf'='CH'; 'mullvad-se-sto-wg-001.conf'='SE'; 'UK-12.conf'='GB'
    'my-home-server.conf'=''; 'AB-12.conf'=''; 'YUMRAM-Free-VPN.conf'=''; 'wg0.conf'=''; 'config-2024.conf'=''
}
foreach($k in $cases.Keys){ $got=Get-YumVpnConfigCountry -FileName $k; Assert-That ($got -eq $cases[$k]) ("Country of '{0}': expected '{1}', got '{2}'." -f $k,$cases[$k],$got) }

# --- tunnel names
$noProv=[pscustomobject]@{Provider='';Server='203.0.113.5'}
Assert-That ((Get-YumVpnTunnelLabel -Info $noProv -FileName 'C:\Users\x\Downloads\pc-US-FREE-102.conf') -eq 'United States - Proton VPN free') 'A Proton free file is named after its country.'
Assert-That ((Get-YumVpnTunnelLabel -Info ([pscustomobject]@{Provider='Mullvad';Server='x'}) -FileName 'mullvad-se-sto-wg-001.conf') -eq 'Sweden - Mullvad') 'A Mullvad file is named after its country.'
Assert-That ((Get-YumVpnTunnelLabel -Info ([pscustomobject]@{Provider='Proton VPN';Server='1.2.3.4'}) -FileName 'home.conf') -eq 'Proton VPN (1.2.3.4)') 'Without a country the old name stays.'
Assert-That ((Get-YumVpnTunnelLabel -Info $noProv -FileName 'home.conf') -eq '203.0.113.5') 'Without a provider or country: the server.'

# --- 5.27.9 (user: "remove 10 countrys thers all slow"): no country offer, no Proton sign-up - the free VPN is the one to use.
$sp=Get-Content (Join-Path $repoRoot 'UI\SecurityPage.ps1') -Raw; $vx=Get-Content (Join-Path $repoRoot 'UI\Xaml\Vpn.xaml') -Raw
Assert-That ($sp -notmatch 'wgcountry|Show-YumVpnCountryMenu|Start-YumVpnCountryAdd' -and $vx -notmatch 'HeroCountry|MoreCountries') 'The country menu and its buttons are gone.'
Assert-That ($sp -notmatch "Get a free config \(Proton VPN\)") 'No "get a Proton config" button.'
Assert-That ($null -eq (Get-Variable -Scope Script -Name YumVpnFreeCountries -ErrorAction SilentlyContinue)) 'No list of free countries.'
if((Get-YumVpnEngine) -eq 'YUMRAM'){ Assert-That (@(New-YumWireGuardRows | Where-Object { $_.Name -like 'Countries*' }).Count -eq 0) 'No Countries row on the VPN page.' }
# 5.28.3 (user: "vpn page dont work"): the page code still asked for MoreCountries after it left Vpn.xaml, so the page
# failed to open. Every control a page looks up must exist in its XAML (checked for every page built this way).
$checked=0
foreach($ps in Get-ChildItem (Join-Path $repoRoot 'UI') -Filter *.ps1){
    $lines=[IO.File]::ReadAllLines($ps.FullName)
    for($i=0;$i -lt $lines.Count;$i++){
        if($lines[$i] -notmatch 'UI\\Xaml\\([A-Za-z0-9]+\.xaml)'){ continue }; $xf=Join-Path $repoRoot ('UI\Xaml\'+$Matches[1]); if(-not (Test-Path $xf)){ continue }
        for($j=$i+1;$j -le [Math]::Min($i+6,$lines.Count-1);$j++){
            if($lines[$j] -match "foreach\(\`$n in ('[^)]*')\)\{ \`$ui\[\`$n\]=\`$window\.FindName\(\`$n\)"){
                $names=@([regex]::Matches($Matches[1],"'([A-Za-z0-9_]+)'") | ForEach-Object { $_.Groups[1].Value }); $xt=[IO.File]::ReadAllText($xf)
                foreach($nm in $names){ Assert-That ($xt -match ('x:Name="{0}"' -f $nm)) ('{0} looks up "{1}", which {2} does not have - the page would not open.' -f $ps.Name,$nm,(Split-Path $xf -Leaf)) }
                $checked++; break
            }
        }
    }
}
Assert-That ($checked -ge 1) 'Found the VPN page''s control list to check.'
Write-Host ('VpnTunnelNamesTest passed ({0} file-name cases; no country offer).' -f $cases.Count)
