#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5: (1) a Store app Windows would not remove: 10 minutes of "waiting…", then "cancelled" - now why, at once;
# (2) programs on an unplugged drive were called "broken entries" and Health suggested removing them.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }

# 1. Store app removal errors in plain words.
Assert-That ((ConvertTo-YumStoreRemoveText -Message 'Deployment failed with HRESULT: 0x80073CFA, Removal failed.') -match 'part of Windows') 'A Windows part says it cannot be removed and where to hide it.'
Assert-That ((ConvertTo-YumStoreRemoveText -Message 'x' -HResult ([int]0x80073D02)) -match 'open right now') 'An open app says close it first.'
Assert-That ((ConvertTo-YumStoreRemoveText -Message 'Access is denied.') -match 'administrator') 'Access denied says to use administrator.'
Assert-That ((ConvertTo-YumStoreRemoveText -Message '') -match 'did not say why') 'No message still gives a next step.'
$ps=[powershell]::Create(); [void]$ps.AddScript({ throw (New-Object Exception 'Deployment failed with HRESULT: 0x80073CFA, Removal failed. Please contact your software vendor.') })
$job=@{Ps=$ps;Handle=$ps.BeginInvoke()}; $until=(Get-Date).AddSeconds(10); while(-not $job.Handle.IsCompleted -and (Get-Date) -lt $until){ Start-Sleep -Milliseconds 100 }
Assert-That ((Receive-YumStoreRemoveError -Job $job) -match 'part of Windows') 'A failed removal job gives its reason.'
$ps=[powershell]::Create(); [void]$ps.AddScript({ 1 }); $job=@{Ps=$ps;Handle=$ps.BeginInvoke()}; while(-not $job.Handle.IsCompleted){ Start-Sleep -Milliseconds 50 }
Assert-That ((Receive-YumStoreRemoveError -Job $job) -eq '') 'A removal that worked gives no error.'
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
Assert-That ($up -match 'if\(\$still -and \$null -ne \$r\.Job -and -not \$running\)') 'The page says why as soon as Windows gives up.'

# 2. A program on a drive letter that is not plugged in is not "broken".
$used=@([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0,1).ToUpperInvariant() })
$free=@([char[]]'QRSTUVWXYZPON' | ForEach-Object { [string]$_ } | Where-Object { $used -notcontains $_ } | Select-Object -First 1)
Assert-That ($free.Count -eq 1) 'Found an unused drive letter for the test.'
$L=$free[0]
Assert-That ((Get-YumUninstallEntryProblem -IsMsi $false -ProductCode '' -UninstallString ('"{0}:\Games\Thing\uninstall.exe"' -f $L) -Location ('{0}:\Games\Thing' -f $L)) -eq '') 'A program on an unplugged drive is not called broken.'
Assert-That ((Get-YumUninstallEntryProblem -IsMsi $false -ProductCode '' -UninstallString ('"{0}:\Games\Thing\uninstall.exe"' -f $L)) -eq '') 'Also without an install folder.'
$gone=Join-Path $env:TEMP ('yum-gone-'+[guid]::NewGuid().ToString('N'))
Assert-That ((Get-YumUninstallEntryProblem -IsMsi $false -ProductCode '' -UninstallString ('"{0}\uninstall.exe"' -f $gone) -Location $gone) -match 'uninstaller is gone') 'A program really gone from a plugged-in drive is still found.'
Write-Host 'UninstallClarityTest passed.'
