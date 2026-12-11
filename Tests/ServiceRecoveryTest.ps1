#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #24): services YUMRAM stops for a moment are restarted from a journal - only finished entries are
# removed, failures (no administrator rights) stay for the next try, later changes by the user or Windows are respected,
# a damaged file is never trusted, and recovery runs only in the instance that keeps running (after elevation).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$tmp=Join-Path $env:TEMP ('yumsvc-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.StateFile=Join-Path $tmp 'state.json'
# Stand-in services: no real service is touched.
$script:fake=@{}
function New-Fake([string]$n,[string]$status='Stopped',[string]$type='Manual',[bool]$denied=$false){ $script:fake[$n]=[pscustomobject]@{Name=$n;Status=$status;StartType=$type;Denied=$denied} }
function Get-Service { param([string]$Name,$ErrorAction) if($script:fake.ContainsKey($Name)){ return $script:fake[$Name] }; if($ErrorAction -eq 'Stop'){ throw "Cannot find any service with service name '$Name'." }; return $null }
function Start-Service { param([string]$Name,$ErrorAction) $s=$script:fake[$Name]; if($s.Denied){ throw "Service '$Name' cannot be started: Cannot open $Name service on computer '.'. Access is denied." }; $s.Status='Running' }
function Test-YumIsElevated { return $script:elevated }
$script:elevated=$false
function Get-Journal { return @(Get-YumServiceJournal | ForEach-Object { $_.Name }) }
try{
    # 1. Stopped -> journal with start type and boot.
    New-Fake 'SvcA'; New-Fake 'SvcB' -denied $true
    [void]$script:Yum.StoppedOptionalServices.Add('SvcA'); [void]$script:Yum.StoppedOptionalServices.Add('SvcB'); Save-YumStoppedServiceState
    $j=@(Get-YumServiceJournal)
    Assert-That ($j.Count -eq 2 -and $j[0].StartType -eq 'Manual' -and [string]$j[0].Boot) 'Stopped services are journaled with their start type and boot.'

    # 2. Not elevated: SvcA starts, SvcB (access denied) stays for the elevated instance.
    $r=Invoke-YumServiceRecovery
    Assert-That (@($r.Restored) -contains 'SvcA' -and @($r.Pending) -contains 'SvcB' -and ((Get-Journal) -join ',') -eq 'SvcB') 'One failure keeps only that entry; the started one is removed.'
    Assert-That (@(Get-YumServiceJournal)[0].LastError -eq 'needs administrator rights' -and @(Get-YumServiceJournal)[0].Attempts -eq 1) 'The pending entry says why and counts attempts.'

    # 3. Elevated relaunch: the same entry is retried and finished.
    $script:elevated=$true; $script:fake['SvcB'].Denied=$false
    $r=Invoke-YumServiceRecovery
    Assert-That (@($r.Restored) -contains 'SvcB' -and -not [IO.File]::Exists($script:Yum.StateFile)) 'The elevated instance restores it and the journal is gone.'

    # 4. Later changes are respected: gone, running, disabled, start type changed, PC restarted.
    New-Fake 'Gone'; New-Fake 'Run'; New-Fake 'Dis'; New-Fake 'Typ'; New-Fake 'Boot'
    $script:Yum.StoppedOptionalServices.Clear(); foreach($n in 'Gone','Run','Dis','Typ','Boot'){ [void]$script:Yum.StoppedOptionalServices.Add($n) }; Save-YumStoppedServiceState
    $script:fake.Remove('Gone'); $script:fake['Run'].Status='Running'; $script:fake['Dis'].StartType='Disabled'; $script:fake['Typ'].StartType='Automatic'
    $raw=[IO.File]::ReadAllText($script:Yum.StateFile) | ConvertFrom-Json
    foreach($x in $raw.Services){ if($x.Name -eq 'Boot'){ $x.Boot=(Get-Date).AddDays(-3).ToUniversalTime().ToString('o') } }
    [IO.File]::WriteAllText($script:Yum.StateFile,(ConvertTo-Json -InputObject $raw -Depth 4))
    $r=Invoke-YumServiceRecovery
    Assert-That (@($r.Restored).Count -eq 0 -and @($r.Dropped).Count -eq 5 -and $script:fake['Boot'].Status -eq 'Stopped' -and $script:fake['Typ'].Status -eq 'Stopped') ('Services changed since (gone, running, disabled, start type, restart) are left as they are: {0}' -f (@($r.Dropped) -join ','))

    # 5. Damaged / odd files are not trusted.
    [IO.File]::WriteAllText($script:Yum.StateFile,'{ not json')
    Assert-That (@(Get-YumServiceJournal).Count -eq 0) 'A damaged journal gives nothing to start.'
    New-Fake 'Ok1'
    [IO.File]::WriteAllText($script:Yum.StateFile,'{"Services":["Ok1","Ok1","bad;name&calc","..\\x",""]}')
    Assert-That (((Get-Journal) -join ',') -eq 'Ok1') 'Duplicates and invalid service names are dropped; an old list of names still works.'
    [IO.File]::WriteAllText($script:Yum.StateFile,('{"Services":['+((1..200 | ForEach-Object { '"S{0}"' -f $_ }) -join ',')+']}'))
    Assert-That (@(Get-YumServiceJournal).Count -eq 64) 'At most 64 entries are read.'
    [IO.File]::WriteAllText($script:Yum.StateFile,('x'*300KB))
    Assert-That (@(Get-YumServiceJournal).Count -eq 0) 'An oversized journal is ignored.'
    Remove-Item $script:Yum.StateFile

    # 6. Order of startup: recovery only after the elevation relaunch and the single-instance check.
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    $iRec=$mw.IndexOf('Restore-YumInterruptedServiceStops'); $iEl=$mw.IndexOf('if(-not (Start-YumElevated))'); $iSi=$mw.IndexOf('if(-not (Test-YumSingleInstance))')
    Assert-That ($iRec -gt $iEl -and $iRec -gt $iSi) 'Interrupted-service recovery runs after the elevation relaunch and the single-instance check.'
    # 5.28.5: "already running?" comes before asking Windows for administrator (clicking YUMRAM in the tray prompted every time).
    $iShow=$mw.IndexOf('if(Send-YumShowToRunning){ return }')
    Assert-That ($iShow -gt 0 -and $iShow -lt $iEl) 'A running YUMRAM is asked to show itself before any administrator prompt.'
    Assert-That ($mw -notmatch "'YUMRAM - Startup Error'") 'Declining the administrator prompt no longer ends in "Startup Error".'

    # 7. YUMRAM closing uses the same rules (a failure keeps its entry).
    $script:elevated=$false; New-Fake 'Close1' -denied $true
    $script:Yum.StoppedOptionalServices.Clear(); [void]$script:Yum.StoppedOptionalServices.Add('Close1')
    Restart-YumOptionalServices
    Assert-That (((Get-Journal) -join ',') -eq 'Close1') 'Closing YUMRAM keeps a service it could not start in the journal.'
    Write-Host 'ServiceRecoveryTest passed.'
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
