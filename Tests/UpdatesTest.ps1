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
$live=@(ConvertTo-YumDeviceUpdateRows -Offers $o -Firmware $f -Gpus @(Get-YumGraphicsDrivers))
Assert-That (@($live | Where-Object { $_.Area -eq 'Driver' -and $_.Action -eq 'wu' }).Count -eq 1 -and @($live | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -like 'open:*' }).Count -eq 1) 'Rows for this PC''s BIOS with the offers.'

# 7. Wiring.
$shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
Assert-That ($shell -match "'Updates'\{Show-YumUpdates\}" -and $shell -match "YumPersistentPages=@\([^)]*'Updates'") 'Updates page reachable and kept alive.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')) -match 'x:Name="Updates"') 'Sidebar button exists.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'UI\\UpdatesPage\.ps1') 'Page loads at startup.'
Write-Host ("UpdatesTest passed. BIOS {0}; stand-in Windows Update: {1} offers ({2} rows) in {3} ms." -f $f.BiosVersion,@($o.Items).Count,$live.Count,$testSw.ElapsedMilliseconds)
