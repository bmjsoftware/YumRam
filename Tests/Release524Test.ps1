#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.24.0: program updates are verified and explained, BIOS date/link, per-user service names, research uses the program
# guide, forced uninstall of unlisted programs, speed & latency test, file kinds, services that run for nothing.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\TypeCache.ps1','Core\Scanner.ps1','Core\Research.ps1','Core\DeviceUpdates.ps1','Core\Uninstaller.ps1','Core\DiskCleanup.ps1','Core\WindowsBloat.ps1','Core\Benchmark.ps1'){ . (Join-Path $repoRoot $m) }

# --- winget results in plain words; what needs administrator rights
$r=Get-YumWingetResult -Code ([int]0x8A150006 -bor 0) -InstallerCode 1603
Assert-That ($r.Hex -eq '0x8A150006' -and -not $r.Ok -and $r.TryAdmin -and $r.Text -match 'administrator') 'Installer 1603 (OpenOffice) is retried as administrator.'
Assert-That ((Get-YumWingetResult -Code 0).Ok) 'Exit 0 is a finished installer.'
$inUse=Get-YumWingetResult -Code ([int]0x8A150101 -bor 0)
Assert-That (-not $inUse.Ok -and -not $inUse.TryAdmin -and $inUse.Text -match 'open') 'Program-in-use is explained and not retried as admin.'
Assert-That ((Get-YumWingetResult -Code ([int]0x8A150109 -bor 0)).Reboot) 'Reboot-to-finish counts as installed with a restart.'
Assert-That ((Get-YumWingetInstallerCode 'Installer failed with exit code: 1603') -eq 1603) 'The installer''s own code is read from winget''s output.'
Assert-That (-not (Test-YumWingetId 'a;b') -and (Test-YumWingetId 'Apache.OpenOffice')) 'Only plain winget IDs reach a command line.'
$sa=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
Assert-That ($sa -match 'function Test-SysWingetId' -and $sa -match "\^\[A-Za-z0-9\]") 'The administrator helper re-checks every ID (5.28.4: Core\Admin\SystemAdmin.ps1).'

# --- nothing is "Updated" until the version is read again
$ok=Get-YumWingetResult 0; $bad=Get-YumWingetResult -Code ([int]0x8A150006 -bor 0) -InstallerCode 1603
$fresh=@([pscustomobject]@{Id='A';Version='1'})
Assert-That ((Resolve-YumUpdateOutcome -Result $ok -Id 'A' -OldVersion '1' -Fresh $fresh) -eq 'NotChanged') 'Installer OK but same version still listed = not updated.'
Assert-That ((Resolve-YumUpdateOutcome -Result $ok -Id 'B' -OldVersion '1' -Fresh $fresh -Installed '2') -eq 'Updated') 'Gone from the list with a new version = updated.'
Assert-That ((Resolve-YumUpdateOutcome -Result $bad -Id 'B' -OldVersion '1' -Fresh $fresh -Installed '1') -eq 'Failed') 'Failed and same version = failed.'
Assert-That ((Resolve-YumUpdateOutcome -Result $bad -Id 'B' -OldVersion '1' -Fresh $fresh -Installed '') -eq 'Removed') 'Old version removed, new not installed = said so.'
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
Assert-That ($up -match 'Start-YumWingetElevated' -and $up -match 'Resolve-YumUpdateOutcome' -and $up -match "'Checking…'") 'The Updates page retries as admin and verifies before Updated.'
Assert-That ($up -match 'function Invoke-YumUpdatesBackground' -and $up -match 'function Invoke-YumPageRevisit' -and [IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumUpdatesBackground') 'The update count refreshes by itself.'

# --- BIOS: exact date, spelled out, direct model page
Assert-That ((ConvertFrom-YumSmbiosDate '06/16/2026') -eq [datetime]'2026-06-16') 'SMBIOS dates are MM/DD/YYYY.'
Assert-That ((ConvertFrom-YumSmbiosDate '20260616000000.000000+000') -eq [datetime]'2026-06-16') 'The raw WMI date keeps its day (no time-zone shift).'
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'ASUSTeK COMPUTER INC.' -Model 'ASUS TUF Gaming A17 FA706IC_FA706IC' -Board 'FA706IC') -eq 'https://www.asus.com/supportonly/fa706ic/helpdesk_bios/') 'ASUS opens the model''s BIOS page.'
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'Dell Inc.' -Model 'XPS 13' -Serial 'ABC1234') -match 'servicetag/ABC1234/drivers') 'Dell opens the PC''s own driver page.'
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'Dell Inc.' -Model 'XPS 13' -Serial 'To be filled by O.E.M.') -notmatch 'servicetag') 'A placeholder serial is not used.'
$fwRow=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Firmware ([pscustomobject]@{Maker='ASUS';Model='X';Board='X';BiosVersion='X.500';BiosVendor='AMI';BiosDate=[datetime]'2026-03-06';SupportUrl='https://x'}) -Gpus @()) | Select-Object -First 1
Assert-That ([string]$fwRow.Text -match 'built 6 Mar 2026' -and [string]$fwRow.Advice -match 'build date') 'The BIOS date is spelled out and explained.'

# --- Intelligence: per-user services, guide-based research
Assert-That (Test-YumPerUserServiceName -Name 'cbdhsvc_d6506' -Known @{cbdhsvc=1}) 'A per-user service instance is recognised.'
Assert-That (-not (Test-YumPerUserServiceName -Name 'Some_Service' -Known @{Some=1})) 'A normal name with an underscore is not.'
Assert-That ((Get-YumServiceStableName -Name 'cbdhsvc_d6506' -DisplayName 'Clipboard User Service_d6506' -Known @{cbdhsvc=1}) -eq 'Clipboard User Service') 'It gets one stable name.'
$sig=[pscustomobject]@{Status='Valid';Signer='CN=Roblox Corporation';Thumbprint='x'}
$pl=Get-YumResearchPlacement -Name 'RobloxPlayerBeta' -Path 'C:\x\Roblox\Versions\v\RobloxPlayerBeta.exe' -Publisher 'Roblox Corporation' -Product 'Roblox' -Signature 'CN=Roblox Corporation' -Category 'Processes' -Risk 'Review' -Reason '' -SignatureEvidence $sig -KnownLabel 'Roblox' -KnownCategory 'Games'
Assert-That ([string]$pl.Placement -eq 'Games / Gaming' -and (Test-YumResearchTerminalResult -PlacementResult $pl)) 'Roblox is researched to a protected game.'
$dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
Assert-That ($dlg -match 'RecheckAll' -and $dlg -match "_\[0-9a-f\]\{4,8\}\$'") 'Re-check all exists and old per-user copies are dropped.'

# --- forced uninstall
$prog=[pscustomobject]@{Kind='Unlisted';Name='Probe';InstallLocation=(Join-Path $env:TEMP ('yum-unlisted-'+[guid]::NewGuid().ToString('N')))}
Assert-That (-not (Test-YumProgramStillInstalled -Program $prog)) 'An unlisted program is installed while its folder exists.'
Assert-That (-not (Start-YumProgramUninstall -Program $prog).Started) 'An unlisted program is removed by YUMRAM, not an uninstaller.'
$unl=@(Get-YumUnlistedPrograms -Registered @(Get-YumInstalledPrograms))
Assert-That (@($unl | Where-Object { [string]$_.InstallLocation -like "$env:windir*" -or [string]$_.Publisher -match '^Microsoft' -and [string]$_.InstallLocation -like "$env:ProgramFiles*" }).Count -eq 0) 'Windows components are never offered for forced removal.'

# --- file kinds, speed test, services for nothing
Initialize-YumDiskWalkType
Assert-That ([YumDiskWalk]::KindOf('.MKV') -eq 'Videos' -and [YumDiskWalk]::KindOf('.pak') -eq 'Game data' -and [YumDiskWalk]::KindOf('.xyz') -eq 'Other') 'Files are grouped by kind.'
$u=[YumDiskWalk]::Analyze($PSScriptRoot,5)
Assert-That ($u.TypeBytes.Count -gt 0 -and [int64]$u.TypeBytes['Code & developer'] -gt 0) 'Measuring a folder counts kinds.'
Initialize-YumLatencyType
$l1=[YumLatencyBench]::ChaseNs(16KB,2000000,2); $big=[YumLatencyBench]::ChaseNs(64MB,500000,1)
Assert-That ($l1 -gt 0.2 -and $l1 -lt 10 -and $big -gt $l1*3) ('Latency test: L1 {0:N1} ns < RAM {1:N0} ns.' -f $l1,$big)
Assert-That ((Get-YumJedecCas -Type 'DDR4' -MTs 3200) -eq 22 -and (Get-YumJedecCas -Type 'DDR5' -MTs 4800) -eq 40) 'Standard CAS latency per speed grade.'
$tw=@(Get-YumIdleServiceTweaks -Classes @{Bluetooth=1;Modem=1;SmartCardReader=1;Biometric=1;Sensor=1})
Assert-That (@($tw | Where-Object { $_.Values[0].Path -notmatch '^SYSTEM\\CurrentControlSet\\Services\\' -or [int]$_.Values[0].Value -ne 3 -or $_.Scope -ne 'Machine' }).Count -eq 0) 'Services are only ever set to start when needed (3), with Undo.'
Assert-That (@($tw | Where-Object { $_.Id -in 'SvcFax','SvcbthserV','SvcSCardSvr' }).Count -eq 0) 'Services for hardware that is present are not offered.'
Write-Host 'Release524Test passed (verified updates, BIOS, Intelligence, forced uninstall, latency, file kinds, idle services).'
