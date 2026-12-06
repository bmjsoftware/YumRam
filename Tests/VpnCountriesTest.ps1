#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.7 (user: "adding at least 10 countrys"): Security > Countries. The 10 free countries (Proton VPN free plan) are
# offered in one menu; a downloaded config is named after its country, taken from the file name only (never looked up
# online), and unknown codes never become a made-up country.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig

# --- the free countries
Assert-That (@($script:YumVpnFreeCountries).Count -ge 10) 'At least 10 free countries are offered.'
foreach($c in $script:YumVpnFreeCountries){ Assert-That ([bool](Get-YumVpnCountryName $c)) "Free country $c has a name." }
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

# --- which countries are added
$tun=@([pscustomobject]@{Label='Netherlands - Proton VPN free'},[pscustomobject]@{Label='Japan - Proton VPN free'},[pscustomobject]@{Label='Proton VPN (1.2.3.4)'},[pscustomobject]@{Label='YUMRAM free VPN (Cloudflare WARP) (x)'})
$st=Get-YumVpnCountryStatus -Tunnels $tun
Assert-That (($st.Added -join ',') -eq 'NL,JP' -and $st.Missing.Count -eq ($script:YumVpnFreeCountries.Count-2)) ('Added countries are found by name (got {0}).' -f ($st.Added -join ','))
$none=Get-YumVpnCountryStatus -Tunnels @()
Assert-That ($none.Added.Count -eq 0 -and $none.Missing.Count -eq $script:YumVpnFreeCountries.Count) 'No tunnels: every country still to add.'

# --- Security page: one Countries row with its menu
if((Get-YumVpnEngine) -eq 'YUMRAM'){
    $rows=@(New-YumWireGuardRows | Where-Object { $_.Action -eq 'wgcountry' })
    Assert-That ($rows.Count -eq 1 -and $rows[0].Name -match '^Countries \(\d+ of \d+ added\)$') 'Security shows one Countries row.'
}
$sp=Get-Content (Join-Path $repoRoot 'UI\SecurityPage.ps1') -Raw
Assert-That ($sp -match "'wgcountry' \{ Show-YumVpnCountryMenu" -and $sp -match 'function Show-YumVpnCountryMenu' -and $sp -match 'function Start-YumVpnCountryAdd') 'Choose a country opens the country menu.'
Assert-That ($sp -match "'wgcountry'\{'wgadd'\}" -and $sp -match "'wgcountry'\{'Add a VPN file I already have'\}") 'The second button adds a file the user already has.'
Assert-That ($sp -match "-Country \(\[string\]\`$w\['Country'\]\)") 'A config downloaded for a picked country is named after it even when its file name does not say.'
Assert-That ($sp -notmatch 'GetNewClosure\(\)\)' ) 'Menu clicks reach YUMRAM''s functions (no closures).'

Write-Host ('VpnCountriesTest passed ({0} free countries, {1} file-name cases).' -f @($script:YumVpnFreeCountries).Count,$cases.Count)
