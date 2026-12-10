#requires -Version 5.1
# 5.19.0 Updates page: rows from Windows Update offers (driver / firmware / Windows), BIOS and graphics lines, maker
# links, the install script (never run here), live read-only lookups, and wiring.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}

# 1. Rows from fake offers.
$offers=[pscustomobject]@{Available=$true;Note='';Items=@(
    [pscustomobject]@{Kind='Driver';Title='Realtek - Audio 6.0.9';UpdateId='11111111-2222-3333-4444-555555555555';Class='Media';Maker='Realtek';Date=(Get-Date).AddDays(-20);SizeMB=40;Severity='';Categories='Drivers';Description='Audio driver';RebootLikely=$true}
    [pscustomobject]@{Kind='Firmware';Title='ASUSTeK - Firmware 501';UpdateId='aaaaaaaa-2222-3333-4444-555555555555';Class='Firmware';Maker='ASUSTeK';Date=(Get-Date).AddDays(-5);SizeMB=12;Severity='';Categories='Drivers';Description='BIOS';RebootLikely=$true}
    [pscustomobject]@{Kind='Windows';Title='2026-11 Cumulative Update';UpdateId='bbbbbbbb-2222-3333-4444-555555555555';Class='';Maker='';Date=(Get-Date);SizeMB=600;Severity='Critical';Categories='Security Updates';Description='';RebootLikely=$true})}
$fw=[pscustomobject]@{Maker='ASUSTeK COMPUTER INC.';Model='TUF Gaming A17';Board='FA706IC';BiosVersion='FA706IC.500';BiosVendor='AMI';BiosDate=(Get-Date).AddYears(-3);SupportUrl='https://www.asus.com/support/download-center/'}
$g=@([pscustomobject]@{Name='NVIDIA GeForce RTX 3050';Version='32.0.15.6094';Date=(Get-Date).AddMonths(-2);Url='https://www.nvidia.com/en-us/drivers/'})
$rows=@(ConvertTo-YumDeviceUpdateRows -Offers $offers -Firmware $fw -Gpus $g)
$drv=@($rows | Where-Object { $_.Area -eq 'Driver' -and $_.Action -eq 'wu' }); $fwr=@($rows | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -eq 'wu' })
Assert-That ($drv.Count -eq 1 -and $drv[0].State -eq 'Warning' -and $drv[0].Data.UpdateId -like '1111*') 'Driver update row.'
Assert-That ($fwr.Count -eq 1 -and $fwr[0].Advice -match 'charger') 'Firmware update row warns about power.'
$bios=@($rows | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -like 'open:*' })[0]
Assert-That ($null -ne $bios -and $bios.Name -match 'FA706IC\.500' -and $bios.StateText -eq 'Check maker' -and $bios.Action -eq 'open:https://www.asus.com/support/download-center/') 'Old BIOS: check the maker''s page.'
$gpu=@($rows | Where-Object { $_.Name -like 'Graphics:*' })[0]
Assert-That ($null -ne $gpu -and $gpu.State -eq 'Good' -and $gpu.Action -like 'open:https://www.nvidia.com*') 'Recent graphics driver with the maker''s link.'
$win=@($rows | Where-Object { $_.Area -eq 'Windows' })[0]
Assert-That ($null -ne $win -and $win.StateText -eq 'Security fix' -and $win.Action -eq 'open:ms-settings:windowsupdate') 'Windows updates: shown, left to Windows Update.'

# 2. Maker links.
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'Dell Inc.' -Model 'XPS') -like 'https://www.dell.com*') 'Dell link.'
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'Unknown Maker' -Model 'Box 1') -like 'https://duckduckgo.com/?q=*') 'Unknown maker: a web search.'
Assert-That ((Get-YumGpuVendorUrl -Name 'AMD Radeon RX 6600') -like 'https://www.amd.com*') 'AMD link.'

# 3. Install script: valid PowerShell, only GUIDs accepted (nothing is installed by this test).
$e=$null; [void][System.Management.Automation.Language.Parser]::ParseInput(([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))),[ref]$null,[ref]$e)   # 5.28.4 (#16): the fixed administrator helper
Assert-That ($e.Count -eq 0) 'Install script parses.'
$threw=$false; try{ [void](Start-YumWuInstall -UpdateIds @("x';calc;'")) }catch{ $threw=$true }
Assert-That $threw 'Anything but an update ID is refused before Windows is asked.'

# 4. Live, read-only.
$f=Get-YumFirmwareInfo; Assert-That ([string]$f.BiosVersion -ne '') ('BIOS read: {0}' -f $f.BiosVersion)
$sw=[Diagnostics.Stopwatch]::StartNew(); $o=Get-YumWindowsUpdateOffers
Assert-That ($o.Available -or [string]$o.Note) 'Windows Update answers or says why not.'
$live=@(ConvertTo-YumDeviceUpdateRows -Offers $o -Firmware $f -Gpus @(Get-YumGraphicsDrivers))

# 5. Wiring.
$shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
Assert-That ($shell -match "'Updates'\{Show-YumUpdates\}" -and $shell -match "YumPersistentPages=@\([^)]*'Updates'") 'Updates page reachable and kept alive.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')) -match 'x:Name="Updates"') 'Sidebar button exists.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'UI\\UpdatesPage\.ps1') 'Page loads at startup.'
Write-Host ("UpdatesTest passed. BIOS {0}; Windows Update: {1} offers in {2} ms ({3} rows)." -f $f.BiosVersion,@($o.Items).Count,$sw.ElapsedMilliseconds,$live.Count)
