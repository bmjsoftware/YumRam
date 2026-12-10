#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:Root=Split-Path -Parent $PSScriptRoot
# 5.28.4 (GitHub #16): where settings, logs and data live - the program folder, except in the admin-only copy the
# no-prompt start runs (App\YUMRAM.ps1 reads its install-root.txt and sets YUMRAM_DATA; honoured only there).
$script:DataRoot=''   # empty = the program folder ($script:Root), as always
try{ $d=[string]$env:YUMRAM_DATA; if($d -and [IO.File]::Exists((Join-Path $script:Root 'install-root.txt')) -and [IO.Directory]::Exists($d)){ $script:DataRoot=$d.TrimEnd('\') } }catch{}
$modules=@('Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\Intelligence.ps1','Core\Native.ps1','Core\MemoryReclaim.ps1','Core\Games.ps1','Core\GamePower.ps1','Core\GameCpuProfiles.ps1','Core\GameLaunch.ps1','Core\Safety.ps1','Core\Bloatware.ps1','Core\Scanner.ps1','Core\Telemetry.ps1','Core\Cleanup.ps1','Core\Controller.ps1','Core\ProcessGuide.ps1','Core\Purpose.ps1','Core\Startup.ps1','Core\StartupDelay.ps1','Core\StartupInventory.ps1','Core\CpuBalance.ps1','Core\LeakWatch.ps1','Core\Elevation.ps1','Core\Updates.ps1','Core\Report.ps1','Core\WindowsBloat.ps1','Core\Community.ps1','Core\LiveReadings.ps1','Core\Diagnostics.ps1','Core\Vram.ps1','Core\DiskCleanup.ps1','Core\Duplicates.ps1','Core\Shredder.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\Defender.ps1','Core\Guard.ps1','Core\Vpn.ps1','Core\WireGuard.ps1','Core\YumVpn.ps1','Core\ClamAv.ps1','Core\YumScan.ps1','Core\RansomGuard.ps1','Core\Dns.ps1','Core\DeviceUpdates.ps1','Core\HealthCheck.ps1','UI\Dialogs.ps1','UI\GameCpuProfilesDialog.ps1','UI\GameLaunchDialog.ps1','UI\Tray.ps1','UI\WindowChrome.ps1','UI\MiniBar.ps1','UI\StartupPage.ps1','UI\WindowsBloatPage.ps1','UI\DiskCleanupPage.ps1','UI\UninstallerPage.ps1','UI\SecurityPage.ps1','UI\UpdatesPage.ps1','UI\HealthPage.ps1','UI\DiagnosticsPage.ps1','UI\CommunityDialog.ps1','UI\Shell.ps1','UI\Themes.ps1','UI\MainWindow.ps1')
# 5.27.5: one log line per start, not one per module. 50 lines a start (and per test run) bypassed the 5 MB rotation
# and grew YUMRAM.log past 8 MB of nothing but "Bootstrap module" lines. A module that fails is still named.
function Write-YumBootLine([string]$Text){ try { $lp=Join-Path $(if($script:DataRoot){$script:DataRoot}else{$script:Root}) 'YUMRAM.log'; $fi=New-Object IO.FileInfo $lp; if($fi.Exists -and $fi.Length -gt 5MB){ $old=[IO.Path]::ChangeExtension($lp,'.old.log'); if(Test-Path -LiteralPath $old){ Remove-Item -LiteralPath $old -Force }; Move-Item -LiteralPath $lp -Destination $old -Force }; Add-Content -LiteralPath $lp -Value ('[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'),$Text) -Encoding UTF8 } catch {} }
foreach($relative in $modules){$path=Join-Path $script:Root $relative; if(-not(Test-Path -LiteralPath $path)){ Write-YumBootLine ("Bootstrap: missing module {0}" -f $relative); throw "Missing module: $path"}; try{ . $path }catch{ Write-YumBootLine ("Bootstrap: module {0} failed: {1}" -f $relative,$_.Exception.Message); throw } }
if(-not ([string]$MyInvocation.PSCommandPath -match '\\Tests\\')){ Write-YumBootLine ("Bootstrap: {0} modules loaded" -f $modules.Count) }

