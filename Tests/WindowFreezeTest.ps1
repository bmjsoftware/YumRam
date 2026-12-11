#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5: four places froze the window ("Not responding"): VPN connect/disconnect, Install and restart, every
# Settings Apply, and Restart File Explorer (which also closed every folder window without asking).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }

# Settings Apply: config is written once per Apply, not once per value (also when a later box throws).
$script:saves=0
function Save-YumConfig { $script:saves++; return $true }
Use-YumConfigBatch { foreach($i in 1..40){ Update-YumConfigValue -Name ('FreezeTest{0}' -f $i) -Value $i } }
Assert-That ($script:saves -eq 1) ("40 values in one Apply are saved once (saved {0} times)." -f $script:saves)
$script:saves=0
try{ Use-YumConfigBatch { Update-YumConfigValue -Name FreezeTestA -Value 1; throw 'bad box' } }catch{}
Assert-That ($script:saves -eq 1 -and -not $script:Yum['ConfigSaveHeld']) 'A failed Apply still saves what it set, and saving is back to normal.'
$script:saves=0; Update-YumConfigValue -Name FreezeTestB -Value 2
Assert-That ($script:saves -eq 1) 'Outside Apply every change is saved at once.'
foreach($i in 1..40){ $script:Yum.Config.Remove(('FreezeTest{0}' -f $i)) }; $script:Yum.Config.Remove('FreezeTestA'); $script:Yum.Config.Remove('FreezeTestB')

$dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
Assert-That ($dl -match 'Use-YumConfigBatch \{') 'Settings Apply holds config saves.'
Assert-That ($dl -match "SelectedItem\.Tag -ne \[string\]\`$script:Yum\.Config\['ElevationMode'\]") 'The administrator task is set up again only when that choice changed.'

# VPN: the tunnel service is started / stopped inside the background job only.
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
$i=$sp.IndexOf("{ `$_ -in 'wgconnect','wgdisconnect' } {"); $j=$sp.IndexOf("'wgremove'",$i); $blk=$sp.Substring($i,$j-$i)
$w=$blk.IndexOf('-Work {'); $before=$blk.Substring(0,$w)
Assert-That ($w -gt 0 -and $before -notmatch 'Set-YumWireGuardTunnelState') 'Connect / disconnect never waits on the window thread.'
Assert-That ($blk -match "WgQueued") 'A second press while connecting waits its turn.'

# Install and restart: downloads in the background (the window timer installs it).
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
$i=$mw.IndexOf('function Invoke-YumInstallUpdate'); $j=$mw.IndexOf('function ',$i+20); $iu=$mw.Substring($i,$j-$i)
Assert-That ($iu -notmatch 'Install-YumUpdate -Info' -and $iu -match 'Start-YumUpdateDownload' -and $iu -match "UpdateInstallNow") 'Install and restart does not download on the window thread.'
Assert-That ($mw -match "if\(-not \`$manual -and -not \(Test-YumAutoUpdateEnabled\)\)") 'A pressed Install works with automatic updates turned off.'

# Restart File Explorer: asks first, no 4-second wait on the window thread.
$cm=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\ContextMenuDialog.ps1'))
Assert-That ($cm -match 'Restart File Explorer now\?' -and $cm -match 'Restart-YumFileExplorer -NoWait') 'Restart File Explorer asks first and does not freeze.'
Write-Host 'WindowFreezeTest passed.'
