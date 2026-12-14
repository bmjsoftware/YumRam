#requires -Version 5.1
# 5.19.0 Updates page: rows from Windows Update offers (driver / firmware / Windows), BIOS and graphics lines, maker
# links, the install script (never run here), live read-only lookups, and wiring.
# 5.28.6 (GitHub #35): no network. The Windows Update search (Microsoft's servers, 5 s to minutes) and ASUS's BIOS list
# are answered by stand-ins, so the real parsing code runs in about a second and a slow server can never block a release.
# Only local readings stay live (BIOS and graphics drivers from WMI).
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$testSw=[Diagnostics.Stopwatch]::StartNew()

# 1. Rows from fake offers.
$offers=[pscustomobject]@{Available=$true;Note='';Items=@(
    [pscustomobject]@{Kind='Driver';Title='Realtek - Audio 6.0.9';UpdateId='11111111-2222-3333-4444-555555555555';Class='Media';Maker='Realtek';Date=(Get-Date).AddDays(-20);SizeMB=40;Severity='';Categories='Drivers';Description='Audio driver';RebootLikely=$true}
    [pscustomobject]@{Kind='Firmware';Title='ASUSTeK - Firmware 501';UpdateId='aaaaaaaa-2222-3333-4444-555555555555';Class='Firmware';Maker='ASUSTeK';Date=(Get-Date).AddDays(-5);SizeMB=12;Severity='';Categories='Drivers';Description='BIOS';RebootLikely=$true}
    [pscustomobject]@{Kind='Windows';Title='2026-11 Cumulative Update';UpdateId='bbbbbbbb-2222-3333-4444-555555555555';Class='';Maker='';Date=(Get-Date);SizeMB=600;Severity='Critical';Categories='Security Updates';Description='';RebootLikely=$true})}
$fw=[pscustomobject]@{Maker='ASUSTeK COMPUTER INC.';Model='TUF Gaming A17';Board='FA706IC';BiosVersion='FA706IC.500';BiosVendor='AMI';BiosDate=(Get-Date).AddYears(-3);SupportUrl='https://www.asus.com/support/download-center/'}
$g=@([pscustomobject]@{Name='NVIDIA GeForce RTX 3050';Version='32.0.15.6094';Date=(Get-Date).AddMonths(-2);DeviceId='PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043&REV_A1\4&1234&0&0008';HardwareIds=@('PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043&REV_A1','PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043','PCI\VEN_10DE&DEV_25A2')})
$rows=@(ConvertTo-YumDeviceUpdateRows -Offers $offers -Firmware $fw -Gpus $g)
$drv=@($rows | Where-Object { $_.Area -eq 'Driver' -and $_.Action -eq 'wu' }); $fwr=@($rows | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -eq 'wu' })
Assert-That ($drv.Count -eq 1 -and $drv[0].State -eq 'Warning' -and $drv[0].Data.UpdateId -like '1111*') 'Driver update row.'
Assert-That ($fwr.Count -eq 1 -and $fwr[0].Advice -match 'charger') 'Firmware update row warns about power.'
$bios=@($rows | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -like 'open:*' })[0]
Assert-That ($null -ne $bios -and $bios.Name -match 'FA706IC\.500' -and $bios.StateText -eq 'Check maker' -and $bios.Action -eq 'open:https://www.asus.com/support/download-center/') 'Old BIOS: check the maker''s page.'
$gpu=@($rows | Where-Object { $_.Name -like 'Graphics:*' })[0]
Assert-That ($null -ne $gpu -and $gpu.State -eq 'Good' -and $gpu.Action -eq 'wusearch' -and $gpu.ActionText -eq 'Look for a driver in Windows Update' -and -not $gpu.Pickable) 'Recent graphics driver: the button looks in Windows Update (5.28.9, TODO 66).'
Assert-That (@($rows | Where-Object { $_.Name -like 'Graphics:*' -and ([string]$_.Action -like 'open:*' -or "$($_.Advice) $($_.Text) $($_.ActionText)" -match '(?i)https?://|www\.|website|download page|maker''s own site|\bapp\b') }).Count -eq 0) 'The graphics line sends nobody to a website or another program.'
$oldGpu=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Firmware $null -Gpus @([pscustomobject]@{Name='AMD Radeon RX 6600';Version='31.0.1';Date=(Get-Date).AddYears(-2);DeviceId='';HardwareIds=@()}))[0]
Assert-That ($oldGpu.State -eq 'Info' -and $oldGpu.StateText -eq 'Older driver' -and $oldGpu.Action -eq 'wusearch') ('An old graphics driver: "Older driver", the same Windows Update button ({0}).' -f $oldGpu.StateText)
$win=@($rows | Where-Object { $_.Area -eq 'Windows' })[0]
Assert-That ($null -ne $win -and $win.StateText -eq 'Security fix' -and $win.Action -eq 'open:ms-settings:windowsupdate') 'Windows updates: shown, left to Windows Update.'

# 2. Maker links.
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'Dell Inc.' -Model 'XPS') -like 'https://www.dell.com*') 'Dell link.'
Assert-That ((Get-YumVendorSupportUrl -Manufacturer 'Unknown Maker' -Model 'Box 1') -like 'https://duckduckgo.com/?q=*') 'Unknown maker: a web search.'
# 5.28.9 (TODO 66, "do it ourselves"): no graphics maker's download page is left anywhere on the Updates page.
$du=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\DeviceUpdates.ps1')); $upPage=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1')); $upXaml=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Updates.xaml'))
foreach($t in @(@('Core\DeviceUpdates.ps1',$du),@('UI\UpdatesPage.ps1',$upPage),@('UI\Xaml\Updates.xaml',$upXaml))){
    Assert-That ($t[1] -notmatch '(?i)Open driver download page|nvidia\.com|amd\.com|intel\.com|Get-YumGpuVendorUrl|makers''{1,2} pages') ('{0}: no graphics maker''s download page or link.' -f $t[0])
}

# 3. Install script: valid PowerShell, only GUIDs accepted (nothing is installed by this test).
$e=$null; [void][System.Management.Automation.Language.Parser]::ParseInput(([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))),[ref]$null,[ref]$e)   # 5.28.4 (#16): the fixed administrator helper
Assert-That ($e.Count -eq 0) 'Install script parses.'
$threw=$false; try{ [void](Start-YumWuInstall -UpdateIds @("x';calc;'")) }catch{ $threw=$true }
Assert-That $threw 'Anything but an update ID is refused before Windows is asked.'

# 4. Windows Update offers, read by the real Get-YumWindowsUpdateOffers from a stand-in update session.
# 5.28.6 (GitHub #35): the live search asked Microsoft's servers and had no time limit; on GitHub it once ran past the
# 120 s test limit and failed a release. New-Object is answered by the stand-in only while the offers are read.
function New-YumFakeWuUpdate([int]$Type,[string]$Title,[string]$Id,[string]$Class,[double]$Bytes,[int]$Reboot,[string]$Severity=''){
    [pscustomobject]@{Type=$Type;Title=$Title;Identity=[pscustomobject]@{UpdateID=$Id};DriverClass=$Class;DriverManufacturer=$(if($Type -eq 2){'Maker'}else{''})
        DriverVerDate=[datetime]'2026-10-01';LastDeploymentChangeTime=[datetime]'2026-11-11';Categories=@([pscustomobject]@{Name='Drivers'},[pscustomobject]@{Name='Security Updates'})
        MaxDownloadSize=$Bytes;MsrcSeverity=$Severity;Description='stand-in';InstallationBehavior=[pscustomobject]@{RebootBehavior=$Reboot}}
}
$script:WuUpdates=@(
    (New-YumFakeWuUpdate 2 'Realtek - Audio 6.0.9' '11111111-2222-3333-4444-555555555555' 'MEDIA' 40MB 0),
    (New-YumFakeWuUpdate 2 'ASUSTeK - System BIOS 501' 'aaaaaaaa-2222-3333-4444-555555555555' 'System' 12MB 1),
    (New-YumFakeWuUpdate 1 '2026-11 Cumulative Update' 'bbbbbbbb-2222-3333-4444-555555555555' '' 600MB 1 'Critical'))
$script:WuFail=''; $script:WuCriteria=''
$script:WuSearcher=[pscustomobject]@{Online=$false}
$script:WuSearcher | Add-Member -MemberType ScriptMethod -Name Search -Value { param($Criteria) $script:WuCriteria=$Criteria; if($script:WuFail){ throw $script:WuFail }; [pscustomobject]@{Updates=$script:WuUpdates} }
$script:WuSession=[pscustomobject]@{ClientApplicationID=''}
$script:WuSession | Add-Member -MemberType ScriptMethod -Name CreateUpdateSearcher -Value { $script:WuSearcher }
function New-Object { param([string]$ComObject) if($ComObject -eq 'Microsoft.Update.Session'){ return $script:WuSession }; throw "Unexpected New-Object in the stand-in: $ComObject" }
try{
    $o=Get-YumWindowsUpdateOffers -TimeoutSeconds 0   # in this thread, so the stand-in answers
    $script:WuFail='Exception from HRESULT: 0x8024402C'; $offline=Get-YumWindowsUpdateOffers -TimeoutSeconds 0
}finally{ Remove-Item -LiteralPath Function:\New-Object -ErrorAction SilentlyContinue }
Assert-That ($o.Available -and $o.Note -eq '' -and @($o.Items).Count -eq 3) ('Windows Update offers are read: '+$o.Note)
Assert-That ($script:WuSession.ClientApplicationID -eq 'YUMRAM' -and $script:WuSearcher.Online -and $script:WuCriteria -eq 'IsInstalled=0 and IsHidden=0') 'Asks online for updates that are not installed or hidden.'
$ok=@($o.Items | Where-Object { $_.Kind -eq 'Driver' })[0]; $of=@($o.Items | Where-Object { $_.Kind -eq 'Firmware' })[0]; $ow=@($o.Items | Where-Object { $_.Kind -eq 'Windows' })[0]
Assert-That ($null -ne $ok -and $ok.UpdateId -like '1111*' -and $ok.Class -eq 'MEDIA' -and $ok.Maker -eq 'Maker' -and $ok.SizeMB -eq 40 -and -not $ok.RebootLikely -and $ok.Date -eq [datetime]'2026-10-01') 'A driver offer: class, maker, size, driver date, no restart.'
Assert-That ($null -ne $of -and $of.UpdateId -like 'aaaa*' -and $of.RebootLikely) 'A driver offer named BIOS is firmware.'
Assert-That ($null -ne $ow -and $ow.Severity -eq 'Critical' -and $ow.Date -eq [datetime]'2026-11-11' -and $ow.Categories -eq 'Drivers, Security Updates' -and $ow.SizeMB -eq 600) 'A Windows offer: severity, release date, categories.'
Assert-That (-not $offline.Available -and @($offline.Items).Count -eq 0 -and $offline.Note -eq 'No internet connection to Windows Update.') 'No internet: says why in plain words.'

# 4b. 5.28.9 (TODO 66): "Look for a driver in Windows Update" - Windows Update's own driver search, read by the real
# Get-YumDriverOffers from the stand-in session (never Microsoft's servers, never an install), matched by hardware ID.
function New-YumFakeWuDriver([string]$Title,[string]$Id,[string]$HwId,[string]$Model,[string]$Date,[bool]$Hidden=$false){
    [pscustomobject]@{Type=2;Title=$Title;Identity=[pscustomobject]@{UpdateID=$Id};DriverClass='Display';DriverManufacturer='NVIDIA';DriverHardwareID=$HwId;DriverModel=$Model;IsHidden=$Hidden
        DriverVerDate=[datetime]$Date;MaxDownloadSize=[double](700MB);Description='stand-in graphics driver';InstallationBehavior=[pscustomobject]@{RebootBehavior=0}}
}
$script:WuUpdates=@(
    (New-YumFakeWuDriver 'NVIDIA - Display - 32.0.15.7000' 'cccccccc-2222-3333-4444-555555555555' 'pci\ven_10de&dev_25a2&subsys_12fc1043' 'NVIDIA GeForce RTX 3050' '2026-11-20'),
    (New-YumFakeWuDriver 'NVIDIA - Display - 32.0.15.6900' 'dddddddd-2222-3333-4444-555555555555' 'PCI\VEN_10DE&DEV_25A2' 'NVIDIA GeForce RTX 3050' '2026-11-25'),
    (New-YumFakeWuDriver 'Other card' 'eeeeeeee-2222-3333-4444-555555555555' 'PCI\VEN_1002&DEV_73FF' 'AMD Radeon RX 6600' '2026-11-01'))
$script:WuFail=''; $script:WuCriteria=''
function New-Object { param([string]$ComObject) if($ComObject -eq 'Microsoft.Update.Session'){ return $script:WuSession }; throw "Unexpected New-Object in the stand-in: $ComObject" }
try{
    $do=Get-YumDriverOffers -TimeoutSeconds 0
    $script:WuFail='Exception from HRESULT: 0x80072EE7'; $doOff=Get-YumDriverOffers -TimeoutSeconds 0; $script:WuFail=''
}finally{ Remove-Item -LiteralPath Function:\New-Object -ErrorAction SilentlyContinue }
Assert-That ($do.Available -and @($do.Items).Count -eq 3 -and $script:WuCriteria -eq "IsInstalled=0 and Type='Driver'") ('Asks Windows Update for drivers that are not installed: {0} / {1}' -f $script:WuCriteria,$do.Note)
$d0=@($do.Items)[0]
Assert-That ($d0.UpdateId -like 'cccc*' -and $d0.HardwareId -eq 'pci\ven_10de&dev_25a2&subsys_12fc1043' -and $d0.Model -eq 'NVIDIA GeForce RTX 3050' -and $d0.Class -eq 'Display' -and $d0.SizeMB -eq 700 -and -not $d0.Hidden -and $d0.Date -eq [datetime]'2026-11-20') 'A driver offer: the hardware ID it is made for, model, class, size, date.'
Assert-That (-not $doOff.Available -and $doOff.Note -eq 'No internet connection to Windows Update.') 'Driver search without internet: says why.'

# Matching is a pure step: stand-in updates, no Windows Update call.
Assert-That ((@(Get-YumDeviceMatchIds -HardwareIds @('PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043&REV_A1','pci\ven_10de&dev_25a2&subsys_12fc1043') -CompatibleIds @('PCI\VEN_10DE&DEV_25A2&REV_A1','PCI\VEN_10DE&CC_030000','PCI\CC_0300')) -join '|') -eq 'PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043&REV_A1|PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043|PCI\VEN_10DE&DEV_25A2&REV_A1') 'Device IDs: hardware IDs first, then compatible IDs that name the chip; "any display adapter" IDs are left out.'
Assert-That ((@(Get-YumDeviceMatchIds -InstanceId 'PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043&REV_A1\4&1234&0&0008') -join '|') -eq 'PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043&REV_A1|PCI\VEN_10DE&DEV_25A2&SUBSYS_12FC1043|PCI\VEN_10DE&DEV_25A2') 'Without Windows'' lists the IDs come from the device path.'
$m=Find-YumDriverUpdateMatch -Updates @($do.Items) -HardwareIds $g[0].HardwareIds -InstalledDate $g[0].Date
Assert-That ($null -ne $m -and $m.UpdateId -like 'cccc*') 'The driver made for this exact card (most specific ID, any letter case) wins over a newer one for the chip in general.'
Assert-That ($null -eq (Find-YumDriverUpdateMatch -Updates @($do.Items) -HardwareIds @('PCI\VEN_8086&DEV_9A49'))) 'Another card''s drivers are never offered.'
$hid=@($do.Items | ForEach-Object { $c=$_.PSObject.Copy(); if($c.UpdateId -like 'cccc*'){ $c.Hidden=$true }; $c })
Assert-That ((Find-YumDriverUpdateMatch -Updates $hid -HardwareIds $g[0].HardwareIds).UpdateId -like 'dddd*') 'A driver hidden in Windows Update is skipped.'
Assert-That ($null -eq (Find-YumDriverUpdateMatch -Updates @($do.Items) -HardwareIds $g[0].HardwareIds -InstalledDate ([datetime]'2026-12-01'))) 'A driver older than the installed one is never offered.'
# 5.28.9 (CEO): only a driver made for this exact device - a device whose IDs could not be read gets none.
Assert-That ($null -eq (Find-YumDriverUpdateMatch -Updates @($do.Items) -HardwareIds @())) 'A device without IDs is never matched by name.'
$noIds=Resolve-YumDriverSearch -Device ([pscustomobject]@{Name='AMD Radeon RX 6600';Version='31.0';Date=$null;HardwareIds=@()}) -Offers $do
Assert-That (-not $noIds.Found -and $noIds.Text -match 'could not read this device''s hardware IDs') ('No IDs: says so ({0}).' -f $noIds.Text)
# Newer = the driver date first, then the version (QA).
Assert-That (Test-YumDriverIsNewer -InstalledDate '2026-01-01' -InstalledVersion '32.0.15.6000' -OfferDate '2026-02-01' -OfferVersion '31.0.1.1') 'A later date is newer (whatever the version says).'
Assert-That (-not (Test-YumDriverIsNewer -InstalledDate '2026-02-01' -InstalledVersion '31.0' -OfferDate '2026-01-01' -OfferVersion '32.0.15.7000')) 'An earlier date is not newer, even with a higher version.'
Assert-That ((Test-YumDriverIsNewer -InstalledDate '2026-02-01' -InstalledVersion '32.0.15.6000' -OfferDate '2026-02-01' -OfferVersion '32.0.15.7000') -and -not (Test-YumDriverIsNewer -InstalledDate '2026-02-01' -InstalledVersion '32.0.15.7000' -OfferDate '2026-02-01' -OfferVersion '32.0.15.7000') -and -not (Test-YumDriverIsNewer -InstalledDate '2026-02-01' -InstalledVersion '32.0.15.7000' -OfferDate '2026-02-01')) 'The same date: newer only with a higher version (same, lower or unknown = not newer).'
Assert-That ((Test-YumDriverIsNewer -InstalledVersion '31.0.1' -OfferVersion '31.0.2') -and -not (Test-YumDriverIsNewer -InstalledVersion '31.0.2' -OfferVersion '31.0.1') -and (Test-YumDriverIsNewer)) 'Without dates the versions decide; with nothing to compare Windows Update''s own offer stands.'
Assert-That ((Get-YumDriverTitleVersion -Title 'NVIDIA - Display - 32.0.15.7000') -eq '32.0.15.7000' -and (Get-YumDriverTitleVersion -Title 'Intel - Display') -eq '') 'The version comes from the update''s name (Windows Update has no version field).'
# Windows Update told not to offer drivers (group policy): said plainly. Read-only, stand-in reader.
$blocked=Resolve-YumDriverSearch -Device ([pscustomobject]@{Name='Intel Iris Xe Graphics';Version='31.0';Date=$null;HardwareIds=@('PCI\VEN_8086&DEV_9A49')}) -Offers $do -PolicyRead { 1 }
Assert-That ($blocked.Text -ceq 'Windows Update is set not to offer drivers on this PC. This is a Windows setting, often made by the PC maker, a settings tool, or a work or school account. YUMRAM leaves it as it is.') ('Policy ExcludeWUDriversInQualityUpdate: {0}' -f $blocked.Text)
Assert-That ((Test-YumWuDriversBlocked -Read { 1 }) -and -not (Test-YumWuDriversBlocked -Read { 0 }) -and -not (Test-YumWuDriversBlocked -Read { $null }) -and -not (Test-YumWuDriversBlocked -Read { throw 'x' })) 'Only the value 1 counts as blocked.'
# 5.28.9 (H, CEO): the group policy key and the same setting from a work or school account / device management (MDM).
$script:readKeys=@()
$gpo={ param($k) $script:readKeys+=$k; if($k -eq 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'){ 1 }else{ $null } }
$mdm={ param($k) $script:readKeys+=$k; if($k -eq 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update'){ 1 }else{ $null } }
$none={ param($k) $script:readKeys+=$k; $null }
Assert-That ((Test-YumWuDriversBlocked -Read $gpo) -and (Test-YumWuDriversBlocked -Read $mdm)) 'Blocked by group policy or by device management (MDM): both are seen.'
$script:readKeys=@(); Assert-That (-not (Test-YumWuDriversBlocked -Read $none) -and ($script:readKeys -join '|') -ceq 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate|HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update') ('Neither set: not blocked; both keys read: {0}' -f ($script:readKeys -join ' | '))
$dvText=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\DeviceUpdates.ps1'))
Assert-That ($dvText -notmatch '(?i)Set-ItemProperty[^\r\n]*ExcludeWUDrivers|New-ItemProperty[^\r\n]*ExcludeWUDrivers|Remove-ItemProperty[^\r\n]*ExcludeWUDrivers') 'YUMRAM only reads the setting, never changes it.'
# Before installing: its name, version, date and device; only it is installed; the restore point only where System Restore is on.
$ir=[pscustomobject]@{Name='Graphics: NVIDIA GeForce RTX 3050 Laptop GPU';Area='Driver';Action='wu';Data=[pscustomobject]@{Title='NVIDIA - Display - 32.0.15.7000';Date=[datetime]'2026-11-20';UpdateId='cccc'}}
$it=Get-YumDriverInstallText -Row $ir
Assert-That ($it -match 'Driver: NVIDIA - Display - 32\.0\.15\.7000' -and $it -match 'Version: 32\.0\.15\.7000' -and $it -match 'Date: 20 Nov 2026' -and $it -match 'For: NVIDIA GeForce RTX 3050 Laptop GPU' -and $it -match 'Only this update is installed' -and $it.Contains('YUMRAM asks Windows for a restore point first (Windows makes at most one a day).')) ('Install question: {0}' -f $it)
Assert-That ((Get-YumDriverUpdateLabel -Row $ir) -eq 'Graphics: NVIDIA GeForce RTX 3050 Laptop GPU: NVIDIA - Display - 32.0.15.7000 (version 32.0.15.7000)') 'The Update selected list names the driver and its version.'
$up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1'))
Assert-That ($up -match "\}else\{ Get-YumDriverInstallText -Row \`$r \}" -and $up -match 'Get-YumDriverUpdateLabel -Row \$_') 'The page asks with these texts (one driver, and Update selected).'

# The answers people read.
$found=Resolve-YumDriverSearch -Device $g[0] -Offers $do
Assert-That ($found.Found -and $found.Update.UpdateId -like 'cccc*' -and $found.Text -eq 'Windows Update has a newer driver for this device: NVIDIA - Display - 32.0.15.7000.') ('Found: {0}' -f $found.Text)
$none=Resolve-YumDriverSearch -Device ([pscustomobject]@{Name='Intel Iris Xe Graphics';Version='31.0';Date=$null;HardwareIds=@('PCI\VEN_8086&DEV_9A49')}) -Offers $do -PolicyRead { $null }
Assert-That (-not $none.Found -and $none.Answered -and $none.Text -eq 'Windows has no newer driver for this device.') ('Not found: the plain sentence ({0}).' -f $none.Text)
$noAns=Resolve-YumDriverSearch -Device $g[0] -Offers $doOff
Assert-That (-not $noAns.Found -and -not $noAns.Answered -and $noAns.Text -eq 'No internet connection to Windows Update.') 'No answer: says why.'

# The graphics line after the search.
$gr=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@([pscustomobject]@{Kind='Driver';Title='NVIDIA - Display - 32.0.15.7000';UpdateId='cccccccc-2222-3333-4444-555555555555';Class='Display';Maker='NVIDIA';Date=[datetime]'2026-11-20';SizeMB=700;Severity='';Categories='Drivers';Description='';RebootLikely=$false})}) -Firmware $null -Gpus $g)
$gRow=@($gr | Where-Object { $_.Name -like 'Graphics:*' })[0]
$after=@(Set-YumDriverSearchResult -Rows $gr -Row $gRow -Result $found)
$nr=@($after | Where-Object { $_.Name -like 'Graphics:*' })[0]
Assert-That ($after.Count -eq 1 -and $nr.Action -eq 'wu' -and $nr.Pickable -and $nr.Data.UpdateId -like 'cccc*' -and $nr.ActionText -eq 'Install driver update…' -and $nr.StateText -eq 'Update ready') ('Found: the line becomes the driver update, installed the usual Windows Update way, and the same update is not listed twice ({0} rows).' -f $after.Count)
Assert-That ($nr.Text -eq ('NVIDIA - Display - 32.0.15.7000  •  NVIDIA  •  version from 20 Nov 2026  •  700 MB  •  this PC has driver 32.0.15.6094') -and $nr.Advice -notmatch '(?i)https?://|website|download page') ('Found line: {0}' -f $nr.Text)
$g2=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Firmware $null -Gpus $g); $r2=$g2[0]
$after2=@(Set-YumDriverSearchResult -Rows $g2 -Row $r2 -Result $none)
Assert-That ($after2.Count -eq 1 -and $r2.Advice -eq 'Windows has no newer driver for this device.' -and $r2.Action -eq '' -and $r2.StateText -eq 'Checked') ('Not found: the plain sentence, no link, no button ({0} / {1}).' -f $r2.Advice,$r2.Action)
$g3=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Firmware $null -Gpus $g); $r3=$g3[0]
[void](Set-YumDriverSearchResult -Rows $g3 -Row $r3 -Result $noAns)
Assert-That ($r3.Action -eq 'wusearch' -and $r3.StateText -eq 'Not checked' -and $r3.Advice -eq 'No internet connection to Windows Update. Press the button to look again.') ('No answer: why, and the button stays ({0}).' -f $r3.Advice)

# Time limit: a hung driver search gives up instead of keeping the page waiting.
$origDrv=${function:Get-YumDriverOffersNow}
try{
    Set-Item -Path Function:\Get-YumDriverOffersNow -Value { Start-Sleep -Seconds 30; [pscustomobject]@{Available=$true;Items=@();Note='late'} }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $hungD=Find-YumDeviceDriverUpdate -Device $g[0] -TimeoutSeconds 2; $sw.Stop()
    Assert-That (-not $hungD.Found -and -not $hungD.Answered -and $hungD.Text -match 'did not answer within 2 seconds' -and $sw.Elapsed.TotalSeconds -lt 10) ('A hung driver search gives up after its time limit ({0:N1} s: {1}).' -f $sw.Elapsed.TotalSeconds,$hungD.Text)
}finally{ Set-Item -Path Function:\Get-YumDriverOffersNow -Value $origDrv }

# Wiring: the button runs the search in the page's background job (never on the window's thread).
Assert-That ($upPage -match "'wusearch' \{ Start-YumDriverSearch -State \`$State -Row \`$r \}" -and $upPage -match '(?s)function Start-YumDriverSearch.{0,1600}Start-YumUpdatesJob -State \$State -Argument \$Row\.Data -Work \{ param\(\$a\) Find-YumDeviceDriverUpdate -Device \$a \}' -and $upPage -match 'Set-YumDriverSearchResult -Rows') 'The button starts the search in the background and shows its answer.'
Assert-That ($du -match '(?s)function Find-YumDeviceDriverUpdate.{0,400}Get-YumDriverOffers -TimeoutSeconds \$TimeoutSeconds') 'The search always has a time limit.'

# 5. ASUS's newest BIOS, read from a stand-in answer (no network): only ASUS's own download server is accepted.
$script:AsusUri=''; $script:AsusPath='/pub/ASUS/nb/Apps_for_Win/FA706IC_316.zip'
function Invoke-WebRequest { param([string]$Uri,[switch]$UseBasicParsing,[int]$TimeoutSec,[string]$UserAgent) $script:AsusUri=$Uri
    [pscustomobject]@{Content=('{{"Status":"SUCCESS","Result":{{"Obj":[{{"Name":"BIOS","Files":[{{"Version":"999","ReleaseDate":"2026/01/02","FileSize":"9 MBytes","Title":"file","DownloadUrl":{{"Global":"/pub/x.cap"}}}}]}},{{"Name":"BIOS Update (Windows)","Files":[{{"Version":"316","ReleaseDate":"2026/10/01","FileSize":"10 MBytes","Title":"BIOS Installer","DownloadUrl":{{"Global":"{0}"}}}}]}}]}}}}' -f $script:AsusPath)} }
try{
    $lt=Get-YumAsusBiosLatest -Code 'FA706IC'
    $script:AsusPath='https://example.com/pub/evil.exe'; $bad=Get-YumAsusBiosLatest -Code 'FA706IC'
}finally{ Remove-Item -LiteralPath Function:\Invoke-WebRequest -ErrorAction SilentlyContinue }
# 5.28.6 (GitHub #35): the search runs on its own thread with a time limit - a hung Windows Update gives a plain note
# within the limit instead of keeping the Updates page and the health check waiting for ever.
$origNow=${function:Get-YumWindowsUpdateOffersNow}
try{
    Set-Item -Path Function:\Get-YumWindowsUpdateOffersNow -Value { Start-Sleep -Seconds 30; [pscustomobject]@{Available=$true;Items=@();Note='late'} }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $hung=Get-YumWindowsUpdateOffers -TimeoutSeconds 2; $sw.Stop()
    Assert-That (-not $hung.Available -and [string]$hung.Note -match 'did not answer within 2 seconds' -and $sw.Elapsed.TotalSeconds -lt 10) ('A hung Windows Update search gives up after its time limit ({0:N1} s, note: {1}).' -f $sw.Elapsed.TotalSeconds,$hung.Note)
    Set-Item -Path Function:\Get-YumWindowsUpdateOffersNow -Value { [pscustomobject]@{Available=$true;Items=@([pscustomobject]@{Kind='Driver';Title='Stand-in driver'});Note=''} }
    $quick=Get-YumWindowsUpdateOffers -TimeoutSeconds 20
    Assert-That ($quick.Available -and @($quick.Items).Count -eq 1 -and [string]@($quick.Items)[0].Title -eq 'Stand-in driver') 'A search that answers in time is returned from its own thread unchanged.'
}finally{ Set-Item -Path Function:\Get-YumWindowsUpdateOffersNow -Value $origNow }
Assert-That ($null -ne $lt -and $lt.Version -eq '316' -and $lt.Url -eq 'https://dlcdnets.asus.com/pub/ASUS/nb/Apps_for_Win/FA706IC_316.zip' -and $lt.Kind -eq 'Windows BIOS updater' -and $lt.Date -eq [datetime]'2026-10-01') 'ASUS: the Windows BIOS updater is preferred, from ASUS''s download server.'
Assert-That ($script:AsusUri -match 'model=fa706ic&' -and $script:AsusUri -like 'https://www.asus.com/*') 'ASUS is asked for this model only.'
Assert-That ($null -eq $bad) 'A download link outside ASUS''s server is refused.'

# 6. Live, read-only and local (WMI): BIOS and graphics drivers, then rows with the stand-in offers.
$f=Get-YumFirmwareInfo -NoOnline; Assert-That ([string]$f.BiosVersion -ne '') ('BIOS read: {0}' -f $f.BiosVersion)
$liveGpus=@(Get-YumGraphicsDrivers)
foreach($lg in $liveGpus){ Assert-That (-not $lg.PSObject.Properties['Url'] -and ([string]$lg.DeviceId -notmatch '\\' -or @($lg.HardwareIds).Count -ge 1)) ('Graphics card {0}: its hardware IDs are read ({1}), no maker''s link.' -f $lg.Name,(@($lg.HardwareIds) -join ', ')) }
$live=@(ConvertTo-YumDeviceUpdateRows -Offers $o -Firmware $f -Gpus $liveGpus)
Assert-That (@($live | Where-Object { $_.Area -eq 'Driver' -and $_.Action -eq 'wu' }).Count -eq 1 -and @($live | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -like 'open:*' }).Count -eq 1) 'Rows for this PC''s BIOS with the offers.'

# 7. Wiring.
$shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
Assert-That ($shell -match "'Updates'\{Show-YumUpdates\}" -and $shell -match "YumPersistentPages=@\([^)]*'Updates'") 'Updates page reachable and kept alive.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')) -match 'x:Name="Updates"') 'Sidebar button exists.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'UI\\UpdatesPage\.ps1') 'Page loads at startup.'
Write-Host ("UpdatesTest passed. BIOS {0}; stand-in Windows Update: {1} offers ({2} rows) in {3} ms." -f $f.BiosVersion,@($o.Items).Count,$live.Count,$testSw.ElapsedMilliseconds)
