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
# failed to open. Every control a page looks up must exist in its XAML.
# 5.28.9 (QA: the check saw only 9 of the pages): every UI\*.ps1 is read. A lookup inside the function that loads a XAML
# (from the load to the next "function" line) must be in THAT XAML; any other lookup (helpers that are handed the
# window) must be in some XAML, or in XAML written into the same file. All three forms count: FindName('X'),
# foreach($n in 'A','B'){ ...FindName($n) } and $names=@('A','B') ... foreach($n in $names){ ...FindName($n) }.
$xdir=Join-Path $repoRoot 'UI\Xaml'
$allX=@{}; foreach($xf in Get-ChildItem $xdir -Filter *.xaml){ $allX[$xf.BaseName]=[IO.File]::ReadAllText($xf.FullName) }
$has={ param($xt,$n) $xt -match ('x:Name="{0}"' -f [regex]::Escape($n)) }
$namesOn={ param([string]$l)
    $r=@(); foreach($m in [regex]::Matches($l,"FindName\(\s*'([A-Za-z0-9_]+)'\s*\)")){ $r+=$m.Groups[1].Value }
    foreach($fe in [regex]::Matches($l,"foreach\s*\(\s*\`$(\w+)\s+in\s+@?\(?((?:\s*'[A-Za-z0-9_]+'\s*,?)+)\)?\s*\)\s*\{[^}]*?FindName\(\s*\`$(\w+)\s*\)")){
        if($fe.Groups[1].Value -eq $fe.Groups[3].Value){ foreach($m in [regex]::Matches($fe.Groups[2].Value,"'([A-Za-z0-9_]+)'")){ $r+=$m.Groups[1].Value } }
    }
    $r }
$scoped=0; $loose=0; $pages=New-Object System.Collections.Generic.HashSet[string]; $miss=New-Object System.Collections.Generic.List[string]
foreach($ps in Get-ChildItem (Join-Path $repoRoot 'UI') -Filter *.ps1){
    $lines=[IO.File]::ReadAllLines($ps.FullName); $own=[IO.File]::ReadAllText($ps.FullName)
    $owner=New-Object 'string[]' $lines.Count
    for($i=0;$i -lt $lines.Count;$i++){
        if($lines[$i] -notmatch 'Xaml\\([A-Za-z0-9]+)\.xaml' -or $Matches[1] -eq 'Theme'){ continue }
        $x=$Matches[1]; if(-not $allX.ContainsKey($x)){ continue }
        for($j=$i;$j -lt $lines.Count -and ($j -eq $i -or $lines[$j] -notmatch '^function '); $j++){ if($null -eq $owner[$j]){ $owner[$j]=$x } }
    }
    $listVars=@{}
    for($i=0;$i -lt $lines.Count;$i++){
        $l=$lines[$i]; $names=@(& $namesOn $l)
        foreach($m in [regex]::Matches($l,"\`$(\w+)\s*=\s*@\(((?:\s*'[A-Za-z0-9_]+'\s*,?)+)\)")){ $listVars[$m.Groups[1].Value]=@([regex]::Matches($m.Groups[2].Value,"'([A-Za-z0-9_]+)'") | ForEach-Object { $_.Groups[1].Value }) }
        foreach($m in [regex]::Matches($l,"foreach\s*\(\s*\`$(\w+)\s+in\s+\`$(\w+)\s*\)\s*\{[^}]*?FindName\(\s*\`$(\w+)\s*\)")){ if($m.Groups[1].Value -eq $m.Groups[3].Value -and $listVars.ContainsKey($m.Groups[2].Value)){ $names+=$listVars[$m.Groups[2].Value] } }
        foreach($n in $names){
            $x=$owner[$i]
            if($x){ $scoped++; [void]$pages.Add($x); if(-not (& $has $allX[$x] $n)){ $miss.Add(('{0}:{1} looks up "{2}", which {3}.xaml does not have - that window would not open' -f $ps.Name,($i+1),$n,$x)) } }
            else{ $loose++; if(-not (& $has $own $n) -and -not @($allX.Values | Where-Object { & $has $_ $n }).Count){ $miss.Add(('{0}:{1} looks up "{2}", which no XAML has' -f $ps.Name,($i+1),$n)) } }
        }
    }
}
Assert-That ($miss.Count -eq 0) ("Controls looked up but missing:`n"+($miss -join "`n"))
# Keeps the check honest: if a code style change makes it see fewer pages or lookups, this fails instead of passing quietly.
Assert-That ($pages.Count -ge 24 -and $scoped -ge 700 -and $loose -ge 40) ('The check saw too little: {0} windows, {1} + {2} lookups.' -f $pages.Count,$scoped,$loose)
Write-Host ('VpnTunnelNamesTest passed ({0} file-name cases; no country offer; {1} windows, {2} lookups checked).' -f $cases.Count,$pages.Count,($scoped+$loose))
