#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (line 89): Setup says that YUMRAM downloads its virus list by itself and that this can be turned off on the
# Security page. This shows the second half: with that switch off nothing is downloaded by itself, also when the list is
# missing or old, in a game or not. Nothing is downloaded here: with the switch off no job may start at all.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

# 1. Setup's words
$cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramSetup.cs'))
Assert-That ($cs.Contains('Text = "Sharing your own results stays off unless you choose it. YUMRAM also downloads its virus list by itself; you can turn that off on the Security page."')) 'Setup says that the virus list is downloaded by itself, and where to turn that off.'
Assert-That ($cs -notmatch 'only connect when you use them') 'Setup no longer says that the virus scanner only connects when it is used.'

# 2. the switch on the Security page is that switch
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Security.xaml')); $sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sx -match '<CheckBox x:Name="ClamAuto" Content="Update the threat database every day"') 'The Security page has the switch.'
Assert-That ($sp.Contains('$ui.ClamAuto.Add_Click({param($s,$e) try{ $script:Yum.Config[''ClamAutoUpdate'']=[bool]$s.IsChecked; [void](Save-YumConfig) }catch{} })')) 'Unticking it is saved as "no automatic download".'

# 3. with the switch off, the background step starts nothing - whatever the state of the list
$script:slOld=$true; $script:slQuiet=$false
function Test-YumThreatListOld { return $script:slOld }
function Test-YumGameQuiet { return $script:slQuiet }
function Test-YumLastScanFindsRecheck { return $false }
foreach($k in 'ClamScanUsb','ClamWeeklyScan','ClamWatchDownloads'){ $script:Yum.Config[$k]=$false }
$script:Yum.Pages=@{}
foreach($old in $true,$false){ foreach($quiet in $false,$true){
    $script:slOld=$old; $script:slQuiet=$quiet
    $script:Yum.Config['ClamAutoUpdate']=$false; $script:Yum['ClamBg']=$null; $script:Yum['LastClamBg']=[datetime]::MinValue
    Invoke-YumClamBackground
    $bg=$script:Yum['ClamBg']
    Assert-That ($null -ne $bg) ('The background step ran (list old: {0}, game: {1}).' -f $old,$quiet)
    Assert-That ($null -eq $bg.Ps -and [string]$bg.Op -eq '') ('Switch off: no download and no other job starts by itself (list old: {0}, game: {1}). Started: {2}' -f $old,$quiet,$bg.Op)
} }

# 4. there is one automatic download in the program, and it sits behind that switch
$starts=[regex]::Matches($sp,[regex]::Escape('& $start ''update''')).Count
Assert-That ($starts -eq 1) ('One place starts the automatic download. Found {0}.' -f $starts)
$a=$sp.IndexOf('if($script:Yum.Config[''ClamAutoUpdate''] -ne $false){'); $u=$sp.IndexOf('& $start ''update'''); $q=$sp.IndexOf('if($quiet){ return }')
Assert-That ($a -gt 0 -and $u -gt $a -and $q -gt $u) 'It comes after the check of the switch and before anything else.'
$callers=@(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'App') -Recurse -File -Filter *.ps1 | ForEach-Object { $n=$_.Name; [IO.File]::ReadAllLines($_.FullName) | Where-Object { $_ -match '\$r=Update-YumThreatDb\b' } | ForEach-Object { $n } })
Assert-That ($callers.Count -eq 2 -and @($callers | Where-Object { $_ -ne 'SecurityPage.ps1' }).Count -eq 0) ('Only the Security page downloads the list: once by itself behind the switch, once on the button. Found: {0}' -f ($callers -join ', '))

Write-Host 'SetupListSentenceTest: PASS'
