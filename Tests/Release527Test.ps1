#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.0: start later, ready-after-sign-in, known problems, own stability test, Simple / Detailed view, restart-aware
# update failures with the official website as a fallback.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\TypeCache.ps1','Core\Uninstaller.ps1','Core\Startup.ps1','Core\StartupDelay.ps1','Core\HealthCheck.ps1','Core\LiveReadings.ps1','Core\Benchmark.ps1','Core\DeviceUpdates.ps1'){ . (Join-Path $repoRoot $m) }
$tmp=Join-Path $env:TEMP ('yum527-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp
try{
    # --- start later
    $app=[pscustomobject]@{Name='X';Friendly='X';HiveName='HKCU';ApprovedKey='Run';Command='"C:\X\x.exe" --tray';ExePath='C:\X\x.exe';Locked=$false;NeedsAdmin=$false;Enabled=$true}
    Assert-That (Test-YumCanDelay $app) 'A Run-key app can start later.'
    $store=[pscustomobject]@{Name='S';Friendly='S';HiveName='HKCU';ApprovedKey='StoreTask';Command='x';ExePath='';Locked=$false;NeedsAdmin=$false;Enabled=$true}
    Assert-That (-not (Test-YumCanDelay $store)) 'A Store task is not started by YUMRAM.'
    $locked=[pscustomobject]@{Name='L';Friendly='L';HiveName='HKCU';ApprovedKey='Run';Command='x';ExePath='';Locked=$true;NeedsAdmin=$false;Enabled=$true}
    Assert-That (-not (Test-YumCanDelay $locked)) 'Security / anti-cheat software is never delayed.'
    Save-YumDelayedStarts -Items @([pscustomobject]@{Key=(Get-YumStartupAppKey $app);Friendly='X';Command=$app.Command;ExePath=$app.ExePath;Seconds=60;Added=''})
    Assert-That ((Test-YumAppDelayed $app) -and @(Get-YumDelayedStarts).Count -eq 1) 'A delayed app is remembered (one-item lists read back as lists).'
    $sd=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\StartupDelay.ps1'))
    Assert-That ($sd -match 'Set-YumStartupAppEnabled -App \$App -Enabled \$false' -and $sd -notmatch 'Register-ScheduledTask') 'Start later uses Task Manager''s switch, no scheduled task (needs no administrator).'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumStartupWatch') 'The startup watch runs from the window timer.'
    # --- ready after sign-in
    Add-YumReadyHistory -Entry ([pscustomobject]@{SignIn='2026-01-01T08:00:00';ReadySeconds=60;Delayed=0;BootMs=0})
    Add-YumReadyHistory -Entry ([pscustomobject]@{SignIn='2026-01-02T08:00:00';ReadySeconds=30;Delayed=2;BootMs=0})
    $rs=Get-YumReadySummary
    Assert-That ($rs.Last -eq 30 -and $rs.Average -eq 45 -and $rs.Text -match 'ready in 30 s') ('Ready summary: {0}' -f $rs.Text)
    # --- known problems
    $bat=New-YumHealthItem 'Hardware' 'Battery holds 45% of its original charge' 'Bad' 'worn' 'Replace it.'
    $before=(Get-YumHealthScore -Items @($bat)).Score
    Set-YumHealthKnown -Item $bat -Known $true
    $next=@(Set-YumHealthKnownStates -Items @((New-YumHealthItem 'Hardware' 'Battery holds 43% of its original charge' 'Bad' 'worn' 'Replace it.')))
    Assert-That ([bool]$next[0].Known -and $next[0].StateText -eq 'Known problem' -and (Get-YumHealthScore -Items $next).Score -gt $before) 'A known problem keeps showing but stops lowering the score, also when the number changes.'
    Set-YumHealthKnown -Item $next[0] -Known $false
    $again=@(Set-YumHealthKnownStates -Items $next)
    Assert-That ($again[0].State -eq 'Bad' -and -not [bool]$again[0].Known -and [string]$again[0].Advice -eq 'Replace it.') 'Count it again restores the problem and its advice exactly.'
    # --- restart pending includes queued system files
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1')) -match 'PendingFileRenameOperations') 'Files queued for the next start count as a pending restart.'
    $up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
    Assert-That ($up -match 'Get-YumWingetHomepage' -and $up -match "'Restart first'" -and $up -match 'Get it from the website') 'Failed updates say Restart first or offer the official website.'
    $w=Get-Command winget.exe -ErrorAction SilentlyContinue
    if($w){ Assert-That ((Get-YumWingetHomepage -Winget $w.Source -Id 'x;y') -eq '') 'Only plain winget IDs are looked up.' }
    # --- support goal and the occasional note (free program, voluntary support, no tracking)
    $dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($dl -match 'function Get-YumDonateGoalText' -and $dl -match 'TotalDays -lt 7' -and $dl -match "SupportNotes'\] -eq \`$false" -and $dl -match 'GainGB -lt 1\.0' -and $dl -match 'TotalMinutes -lt 10') 'The support note: 1 GB+ freed, once a week at most, not right after start, switchable off.'
    Assert-That ($dl -notmatch 'Invoke-WebRequest|Invoke-RestMethod|WebClient' -or ($dl -split 'function Invoke-YumSupportNote')[1].Split([char]0x7D)[0] -notmatch 'Invoke-Web') 'The support note sends nothing.'
    $def=Get-Content -LiteralPath (Join-Path $repoRoot 'Config\default-config.json') -Raw | ConvertFrom-Json
    Assert-That ([string]$def.DonateGoalText -match 'Goal 1' -and [bool]$def.SupportNotes) 'The goal is worded in settings.'    # --- own stability test (short)
    $st=Invoke-YumStabilityTest -CpuSeconds 3 -RamPasses 1
    $stItem=@($st.Items)[0]
    $stPassed=($st.Ok -and $st.CpuErrors -eq 0 -and $st.RamErrors -eq 0 -and $stItem.Name -match 'passed')
    $stSkippedForMemory=($st.RamAllocationFailed -and -not $st.RamTestCompleted -and -not $st.Ok -and $st.CpuErrors -eq 0 -and $st.RamErrors -eq 0 -and $stItem.State -eq 'Info' -and $stItem.StateText -eq 'Not tested' -and $stItem.Name -match 'incomplete')
    Assert-That ($stPassed -or $stSkippedForMemory) ('Stability test result is accurate: {0}' -f $stItem.Name)

    # Exercise more than one 64 MiB allocation, including the final partial block, through all three patterns.
    $ramProbe=New-Object YumStress+Run
    [YumStress]::StartRam($ramProbe,65,3)
    $ramDeadline=[datetime]::UtcNow.AddSeconds(60)
    while(-not $ramProbe.RamDone -and [datetime]::UtcNow -lt $ramDeadline){ Start-Sleep -Milliseconds 50 }
    Assert-That ($ramProbe.RamDone) 'The chunked RAM test finishes within 60 seconds.'
    Assert-That (-not $ramProbe.RamAllocationFailed -and $ramProbe.RamMB -eq 65 -and $ramProbe.RamPasses -eq 3 -and $ramProbe.RamErrors -eq 0) ('The 65 MiB three-pattern RAM test crosses a chunk boundary without errors. MB={0}; passes={1}; errors={2}; allocation failed={3}.' -f $ramProbe.RamMB,$ramProbe.RamPasses,$ramProbe.RamErrors,$ramProbe.RamAllocationFailed)

    # Cancelling before the RAM phase must not reserve the (potentially large) test allocation.
    $cancelledRam=New-Object YumStress+Run
    $cancelledRam.Cancel=$true
    [YumStress]::StartRam($cancelledRam,2048,1)
    $cancelDeadline=[datetime]::UtcNow.AddSeconds(10)
    while(-not $cancelledRam.RamDone -and [datetime]::UtcNow -lt $cancelDeadline){ Start-Sleep -Milliseconds 25 }
    Assert-That ($cancelledRam.RamDone -and $cancelledRam.RamMB -eq 0 -and -not $cancelledRam.RamAllocationFailed) 'A cancelled RAM test exits without allocating memory.'
    # --- Simple / Detailed view
    $hp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\HealthPage.ps1'))
    Assert-That ($hp -match 'function Select-YumSimpleRows' -and $hp -match 'function Switch-YumViewMode' -and [IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')) -match 'Select-YumSimpleRows') 'Simple / Detailed view on Health and Security.'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host 'Release527Test passed (start later, ready time, known problems, restart-aware updates, stability test, views).'
