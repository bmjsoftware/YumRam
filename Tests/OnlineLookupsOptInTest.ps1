#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO): looking up unknown programs online is one switch, off unless you turn it on, and it says exactly what
# goes where. "Ask Google AI" is gone; Search the web is a plain Bing search you start with a click.
#   1. default off; a saved "on" from before (setup ticked it for everyone) goes off once; turning it on again is kept;
#   2. setup trusts a saved "on" only after that; 3. the switch names Bing, Pollinations.ai and Wikipedia;
#   4. no Google AI Mode anywhere; Search the web = Bing with only the name and publisher.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$checks=0; function Pass { $script:checks++ }

$def=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
Assert-That (-not [bool]$def.EnableOnlineResearch) 'New installs start with online lookups off.'; Pass

$tmp=Join-Path $env:TEMP ('yumram-lookups-test-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $tmp 'Config') -Force | Out-Null
try{
    Copy-Item (Join-Path $repoRoot 'Config\default-config.json') (Join-Path $tmp 'Config\default-config.json')
    Copy-Item (Join-Path $repoRoot 'VERSION') (Join-Path $tmp 'VERSION')
    $user=Get-Content (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    $user.EnableOnlineResearch=$true
    $user | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $tmp 'config.json') -Encoding UTF8
    . (Join-Path $repoRoot 'App\Bootstrap.ps1')
    $script:Root=$tmp
    Initialize-YumConfig
    Assert-That (-not [bool]$script:Yum.Config.EnableOnlineResearch -and [bool]$script:Yum.Config['OnlineLookupsOptIn5288']) 'A saved "on" from before 5.28.8 goes off once.'; Pass
    Update-YumConfigValue -Name EnableOnlineResearch -Value $true
    Initialize-YumConfig
    Assert-That ([bool]$script:Yum.Config.EnableOnlineResearch) 'Turned on again in Settings: it stays on.'; Pass
    $saved=[IO.File]::ReadAllText((Join-Path $tmp 'config.json'))
    Assert-That ($saved -match '"OnlineLookupsOptIn5288"\s*:\s*true') 'The one-time switch-off is remembered in the saved settings.'; Pass
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

$setup=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramSetup.cs'))
Assert-That ($setup -match 'CurrentChoice\(dir, "OnlineLookupsOptIn5288", false\) && CurrentChoice\(dir, ChoiceKeys\[1\], false\)' -and $setup -match 'Bing, Pollinations\.ai, Wikipedia') 'Setup: unticked unless the user turned it on after 5.28.8, and it names who gets the names.'; Pass

$set=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
$cb=[regex]::Match($set,'<CheckBox x:Name="EnableOnlineResearch"[^>]*>').Value
Assert-That ($cb -match 'Content="Look up unknown programs online"' -and $cb -match 'Off unless you turn it on' -and $cb -match 'Bing \(Microsoft\)' -and $cb -match 'Pollinations\.ai' -and $cb -match 'Wikipedia' -and $cb -match 'Nothing else is sent') ('The switch says what is sent and to whom: {0}' -f $cb); Pass

$src=@('Core\Uninstaller.ps1','UI\UninstallerPage.ps1','UI\Dialogs.ps1','UI\Xaml\Uninstaller.xaml','UI\Xaml\ProgramInfo.xaml','UI\Xaml\Intelligence.xaml','Core\Scanner.ps1') | ForEach-Object { [IO.File]::ReadAllText((Join-Path $repoRoot $_)) }
$all=$src -join "`n"
Assert-That ($all -notmatch 'udm=50' -and $all -notmatch 'Ask Google AI' -and $all -notmatch 'google\.com/search') 'No Google AI Mode and no "Ask Google AI" left.'; Pass
Assert-That (([regex]::Matches($all,'x:Name="WebSearch"')).Count -eq 1 -and $all -match 'x:Name="SearchOnline" Content="[^"]*Search the web') 'One Search the web button in the program window, one in Intelligence; the Uninstall page keeps only Look it up.'; Pass

. (Join-Path $repoRoot 'Core\Uninstaller.ps1')
$u=Get-YumProgramSearchUrl -Name 'CurseForge 1.328.0-43478' -Publisher 'Overwolf Ltd.'
Assert-That ($u -match '^https://www\.bing\.com/search\?q=CurseForge%20Overwolf' -and $u -notmatch 'safe|uninstall') ('Search the web: Bing, only the name (no version) and publisher: {0}' -f $u); Pass
# 5.28.8 (CEO, QA's claim check): the pages that open see an honest visit from YUMRAM, and Look it up never asks the Store.
Assert-That ($cb -match 'those sites see a visit from YUMRAM' -or $set -match 'those sites see a visit from YUMRAM') 'Settings says the result pages see a visit from YUMRAM (its User-Agent says so).'; Pass
$un=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1'))
Assert-That ($un -match "@\('list','--name',\`$clean,'--source','winget','--accept-source-agreements','--disable-interactivity'\) -TimeoutSec \`$TimeoutSec" -and ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Research.ps1'))) -match 'User-Agent''\]="YUMRAM/\$version"') 'Look it up lists only the winget source (never the Microsoft Store service); research says it is YUMRAM.'; Pass
Write-Host ('OnlineLookupsOptInTest passed ({0} checks).' -f $checks)
