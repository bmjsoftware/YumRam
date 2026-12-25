#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-086): an automatic update never restarts YUMRAM in the middle of a virus scan, an install, or other work of its
# own, and the text says so. "Install and restart" waits only for work that changes the PC. No update is downloaded or installed.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$page={ param([hashtable]$Tag) [pscustomobject]@{Window=[pscustomobject]@{Tag=$Tag}} }
$script:Yum.Pages=@{}; $script:Yum.Snapshot=$null

# ---- 1. What counts as work
Assert-That ((Get-YumWorkInProgress) -eq '' -and (Get-YumUpdateBlocker) -eq '' -and (Get-YumUpdateBlocker -Pressed) -eq '') 'Nothing going on: nothing to wait for.'
$script:Yum.Pages=@{Security=(& $page @{Busy=$true;Jobs=0})}
Assert-That ((Get-YumUpdateBlocker) -eq 'a virus scan or security check is running') ('A virus scan: {0}' -f (Get-YumUpdateBlocker))
Assert-That ((Get-YumUpdateBlocker -Pressed) -eq '') 'Pressed by the user: a scan does not hold it up.'
$script:Yum.Pages=@{Updates=(& $page @{Busy=$true;Jobs=0})}
Assert-That ((Get-YumUpdateBlocker) -match 'Updates page' -and (Get-YumUpdateBlocker -Pressed) -match 'Updates page') 'An install on the Updates page holds up both.'
foreach($k in 'Uninstaller','WindowsBloat','DiskCleanup'){ $script:Yum.Pages=@{$k=(& $page @{Busy=$true})}; Assert-That ([bool](Get-YumUpdateBlocker) -and [bool](Get-YumUpdateBlocker -Pressed)) ('{0} at work holds up both.' -f $k) }
$script:Yum.Pages=@{Updates=(& $page @{Busy=$false;UpdateProc=@{Proc=[pscustomobject]@{HasExited=$false}}})}; Assert-That ([bool](Get-YumUpdateBlocker -Pressed)) 'WinGet still at work holds up both.'
$script:Yum.Pages=@{Vpn=(& $page @{Busy=$false;Jobs=2})}; Assert-That ((Get-YumUpdateBlocker) -match 'VPN') 'A job on the VPN page too.'
$script:Yum.Pages=@{Health=(& $page @{Busy=$false;SpeedBusy=$true})}; Assert-That ((Get-YumUpdateBlocker) -match 'health check') 'And a test on the Health page.'
$script:Yum.Pages=@{About=(& $page @{}); Broken=$null; Text=(& $page $null)}; Assert-That ((Get-YumUpdateBlocker) -eq '') 'Pages without work are no reason, whatever they hold.'
$script:Yum.Pages=@{}
foreach($n in 'WipeJob','ShredBusy','DiskAutoRunning'){ $script:Yum[$n]=$true; Assert-That ([bool](Get-YumUpdateBlocker) -and [bool](Get-YumUpdateBlocker -Pressed)) ('{0} holds up both.' -f $n); $script:Yum[$n]=$null }
$script:Yum['ClamBg']=@{Ps='x';Op='weekly';Handle=[pscustomobject]@{IsCompleted=$false}}; Assert-That ((Get-YumUpdateBlocker) -eq 'a virus scan is running') 'The weekly scan in the background.'
$script:Yum['ClamBg'].Handle=[pscustomobject]@{IsCompleted=$true}; Assert-That ((Get-YumUpdateBlocker) -eq '') 'Finished: no reason any more.'; $script:Yum['ClamBg']=$null
# A page that is stuck does not keep updates away for good.
$script:Yum.Pages=@{Security=(& $page @{Busy=$true})}; $t=Get-Date; $script:Yum['WorkSince']=$null
Assert-That ([bool](Get-YumWorkInProgress -Now $t) -and [bool](Get-YumWorkInProgress -Now $t.AddHours(23)) -and (Get-YumWorkInProgress -Now $t.AddHours(25)) -eq '') 'After a whole day a busy page is stuck and no longer counts.'
$script:Yum.Pages.Security.Window.Tag.Busy=$false; [void](Get-YumWorkInProgress); $script:Yum.Pages.Security.Window.Tag.Busy=$true; Assert-That ([bool](Get-YumWorkInProgress -Now $t.AddHours(26))) 'New work counts again.'
'What counts: OK'

# ---- 2. The real step that installs: it stops and says why
$script:Applied=0
function Invoke-YumApplyStagedUpdate { $script:Applied++ }
function Exit-YumApp { }
function Start-YumUpdateCheck { }
function Receive-YumUpdateDownload { return $null }
function Get-YumUpdateInstallBlock { param($Version) return '' }
function Test-YumAutoUpdateEnabled { return $true }
function Remove-YumOldUpdateFolders { }
function Add-YumUpdateAttempt { param($Version) }
function Show-YumTrayNotice { param($Title,$Text) }
function Update-YumConfigValue { param($Name,$Value) }
$script:Yum.Ui=@{UpdateText=[pscustomobject]@{Text=''}}; $script:Yum.Window=[pscustomobject]@{IsVisible=$false}
$script:Yum['UpdateInfo']=[pscustomobject]@{Status='Available';Latest='9.9.9'}; $script:Yum['UpdateStaged']=$env:TEMP; $script:Yum['UpdateStagedVersion']='9.9.9'; $script:Yum['UpdateStagedFiles']=$null
$go={ param([bool]$Pressed) $script:Yum['LastAutoUpdateTick']=[datetime]::MinValue; $script:Yum['LastUpdateCheckAsk']=Get-Date; $script:Yum['UpdateInstallNow']=$Pressed; Update-YumAutoUpdate }
$script:Yum['WorkSince']=$null
& $go $false; Assert-That ($script:Applied -eq 0 -and $script:Yum.Ui.UpdateText.Text -match 'waits because a virus scan or security check is running, and installs by itself after that') ('Scan running, not installed: {0}' -f $script:Yum.Ui.UpdateText.Text)
$script:Yum.Pages=@{Updates=(& $page @{Busy=$true})}
& $go $true; Assert-That ($script:Applied -eq 0 -and $script:Yum.Ui.UpdateText.Text -match 'waits because the Updates page is working, and installs right after that') ('Pressed during an install: {0}' -f $script:Yum.Ui.UpdateText.Text)
$script:Yum.Pages.Updates.Window.Tag.Busy=$false
& $go $false; Assert-That ($script:Applied -eq 1) 'Everything finished: it installs.'
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); Assert-That ($mw -notmatch 'it only waits while you play' -and $mw -match 'while YUMRAM is busy, for example with a virus scan or an update') 'The banner no longer promises that it waits only for games.'
'The step: OK'
'UpdateWaitsForWorkTest passed: an update never cuts off work.'
