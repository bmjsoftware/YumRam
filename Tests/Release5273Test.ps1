#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.3: leftovers of programs removed earlier (IObit-style), tasks and start-with-Windows entries, file counts.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $repoRoot 'Core\Uninstaller.ps1')

$box=Join-Path $env:TEMP ('yum5273-'+[guid]::NewGuid().ToString('N'))
try{
    $prog=Join-Path $box 'Program Files'; $data=Join-Path $box 'AppData'; $menu=Join-Path $box 'Start Menu'
    foreach($d in $prog,$data,$menu){ New-Item -ItemType Directory $d | Out-Null }
    $old=(Get-Date).AddDays(-400)
    $mk={ param([string]$Dir,[string[]]$Files,[datetime]$When) New-Item -ItemType Directory $Dir -Force | Out-Null; foreach($f in $Files){ $p=Join-Path $Dir $f; [IO.File]::WriteAllText($p,('x'*70000)); (Get-Item -LiteralPath $p).LastWriteTime=$When }; (Get-Item -LiteralPath $Dir).LastWriteTime=$When }
    & $mk (Join-Path $prog 'Zorbly Old Tool') @('settings.ini','readme.txt') $old          # orphan, no programs inside -> listed, not ticked (5.29.3, Q-055)
    & $mk (Join-Path $prog 'Emptyo') @() $old                                             # orphan, really empty -> ticked
    & $mk (Join-Path $prog 'Quxx Portable') @('quxx.exe') $old                            # orphan with a program -> listed, not ticked
    & $mk (Join-Path $prog 'Fancy Editor Pro') @('data.bin') $old                         # matches an installed program -> never listed
    & $mk (Join-Path $prog 'Fresh Thing') @('a.txt') (Get-Date)                           # changed recently -> not listed
    & $mk (Join-Path $prog 'Microsoft Something') @('a.txt') $old                         # Windows / shared names -> never
    & $mk (Join-Path $prog 'Used By Service') @('svc.dat') $old                           # an installed program's icon lives here -> never
    & $mk (Join-Path $data 'Blorpo Games') @('save1.dat') $old                            # old settings -> listed, never ticked
    & $mk (Join-Path $data 'Recent Settings') @('s.json') (Get-Date).AddDays(-20)        # settings used lately -> not listed
    # Shortcuts: one to a file that is gone, one to a file that exists.
    $sh=New-Object -ComObject WScript.Shell
    $gone=$sh.CreateShortcut((Join-Path $menu 'Gone App.lnk')); $gone.TargetPath=(Join-Path $box 'nowhere\gone.exe'); $gone.Save()
    $here=$sh.CreateShortcut((Join-Path $menu 'Here App.lnk')); $here.TargetPath=(Join-Path $env:windir 'notepad.exe'); $here.Save()
    $installed=@(
        [pscustomobject]@{Name='Fancy Editor Pro 2.1';Publisher='Fancy Soft';InstallLocation='';DisplayIcon='';UninstallString=''},
        [pscustomobject]@{Name='Other App';Publisher='Someone';InstallLocation='';DisplayIcon=(Join-Path $prog 'Used By Service\icon.ico');UninstallString=''}
    )
    $rows=@(Find-YumOrphanLeftovers -Programs $installed -Roots @(@{P=$prog;Kind='Program'},@{P=$data;Kind='Data'}) -MenuFolders @($menu) -NoSystem)
    $by={ param([string]$Leaf) @($rows | Where-Object { [IO.Path]::GetFileName([string]$_.Path) -eq $Leaf }) | Select-Object -First 1 }
    $z=& $by 'Zorbly Old Tool'; Assert-That ($null -ne $z -and -not [bool]$z.Ticked -and [string]$z.Note -match 'plug-ins' -and [int]$z.Files -eq 2 -and [double]$z.SizeMB -gt 0) 'An old program folder nothing owns is found, with its file count, but not ticked: it may hold another program''s plug-ins.'
    $em=& $by 'Emptyo'; Assert-That ($null -ne $em -and [bool]$em.Ticked -and [int]$em.Files -eq 0) 'Only a really empty one is ticked.'
    $q=& $by 'Quxx Portable'; Assert-That ($null -ne $q -and -not [bool]$q.Ticked -and [string]$q.Note -match 'check before') 'A folder with a program in it is listed but never ticked.'
    foreach($n in 'Fancy Editor Pro','Fresh Thing','Microsoft Something','Used By Service','Recent Settings','Here App.lnk'){ Assert-That ($null -eq (& $by $n)) "Must never be listed: $n" }
    $b=& $by 'Blorpo Games'; Assert-That ($null -ne $b -and -not [bool]$b.Ticked -and [string]$b.Note -match 'your own files') 'An old settings folder is listed, unticked, with a warning about saves.'
    $g=& $by 'Gone App.lnk'; Assert-That ($null -ne $g -and [bool]$g.Ticked -and $g.Type -eq 'Shortcut') 'A shortcut to a program that is gone is found and ticked.'
    # Removal goes to the Recycle Bin and is reported.
    $script:Yum.ConfigDirectory=$box
    $done=@(Remove-YumProgramLeftovers -Program ([pscustomobject]@{Name='Leftovers of removed programs';Version='';Publisher=''}) -Items @($z,$g))
    Assert-That (@($done | Where-Object Removed).Count -eq 2 -and -not (Test-Path -LiteralPath $z.Path) -and -not (Test-Path -LiteralPath $g.Path)) ('Removed: '+(($done | ForEach-Object { $_.Path+' '+$_.Result }) -join '; '))
} finally { Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }

# Missing-file check: only fixed local drives, never system launchers.
Assert-That (Test-YumLocalFileMissing -Path 'C:\no\such\program.exe') 'A missing file on C: counts as gone.'
Assert-That (-not (Test-YumLocalFileMissing -Path (Join-Path $env:windir 'System32\rundll32.exe'))) 'rundll32 is never "gone".'
Assert-That (-not (Test-YumLocalFileMissing -Path '\\server\share\app.exe') -and -not (Test-YumLocalFileMissing -Path 'app.exe')) 'Network and relative paths are never judged.'
# Scheduled tasks and start-with-Windows entries are read and removed with a backup.
$u=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1'))
Assert-That ($u -match "'Task' \{" -and $u -match 'Export-ScheduledTask' -and $u -match "'Startup' \{" -and $u -match 'Remove-ItemProperty') 'Tasks and startup entries are backed up before removal.'
Assert-That (@(Get-YumRunEntries).Count -ge 0 -and @(Get-YumTaskLaunches | Where-Object { $_.TaskPath -like '\Microsoft\*' }).Count -eq 0) 'Windows'' own tasks are never considered.'
# 5.28.4 (GitHub #21): the leftover scan moved from the Uninstaller page to Disk cleanup.
$x=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml')); $pg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1'))
Assert-That ($x -match 'x:Name="Orphans"' -and $pg -match 'function Show-YumOrphanLeftovers' -and $u -match 'files, ') 'Disk cleanup has the leftover scan and shows file counts.'
# Disk cleanup on every drive: Steam libraries (from Steam's own list) and chkdsk fragments; measuring reports progress.
. (Join-Path $repoRoot 'Core\DiskCleanup.ps1')
$cats=@(Get-YumDiskJunkCategories); Assert-That (@($cats | Where-Object Key -eq 'SteamLibraries').Count -eq 1 -and @($cats | Where-Object Key -eq 'DiskCheck').Count -eq 1) 'Every-drive categories exist.'
Assert-That (@($cats | Where-Object { $_.Key -in 'SteamLibraries','DiskCheck' -and ($_.Advice -ne 'YourCall' -or [bool]$_.Auto) }).Count -eq 0) 'Every-drive categories are your call and never in the automatic clean.'
Assert-That (@(Get-YumSteamLibraryJunk | Where-Object { $_ -notmatch '\\steamapps\\(shadercache|temp|workshop\\temp)$' }).Count -eq 0) 'Only shader caches and temp folders of Steam libraries.'
Assert-That (@(Get-YumDiskCheckFolders | Where-Object { [IO.Path]::GetFileName($_) -notmatch '^FOUND\.\d{3}$' }).Count -eq 0) 'Only FOUND.nnn folders.'
$mp=[hashtable]::Synchronized(@{}); $mrows=@(Measure-YumDiskJunk -Progress $mp)
Assert-That ($mrows.Count -eq $cats.Count -and [int]$mp['Done'] -eq $cats.Count -and [int]$mp['Total'] -eq $cats.Count) 'Measuring reports every category as done.'
$dcx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
Assert-That ($dcx -match 'x:Name="SumDrivesMore"' -and $dcx -match 'x:Name="UsageExplorer"') 'Disk cleanup shows other drives and opens File Explorer.'
# BIOS: ASUS's newest BIOS for the model is compared with the PC's; an older BIOS gets ASUS's own updater link.
. (Join-Path $repoRoot 'Core\DeviceUpdates.ps1')
Assert-That ((Compare-YumBiosVersion 'FA706IC.500.TPMB' '302') -eq 1 -and (Compare-YumBiosVersion 'FA706IC.301' '302') -eq -1 -and (Compare-YumBiosVersion 'X505.302' '302') -eq 0 -and $null -eq (Compare-YumBiosVersion 'F.20' '302')) 'BIOS versions compare by number.'
Assert-That ($null -eq (Get-YumAsusBiosLatest -Code 'bad code!')) 'Odd model codes are never sent.'
$fake=[pscustomobject]@{Maker='ASUSTeK COMPUTER INC.';Model='ASUS Test FX000';Board='FX000';BiosVersion='FX000.301';BiosVendor='AMI';BiosDate=(Get-Date).AddYears(-1);SupportUrl='https://www.asus.com/supportonly/fx000/helpdesk_bios/'
    Latest=[pscustomobject]@{Version='305';Date=[datetime]'2025-01-02';Size='9 MB';Url='https://dlcdnets.asus.com/pub/ASUS/x/FX000_305.exe';Kind='Windows BIOS updater';Title='BIOS Update for Windows'}}
$bios=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Firmware $fake -Gpus @()) | Where-Object Area -eq 'Firmware' | Select-Object -First 1
Assert-That ($bios.StateText -eq 'Update available' -and $bios.Action -eq 'open:https://dlcdnets.asus.com/pub/ASUS/x/FX000_305.exe' -and $bios.ActionText -match '305') 'An older BIOS gets the direct ASUS updater.'
$fake.BiosVersion='FX000.305'; $bios=@(ConvertTo-YumDeviceUpdateRows -Offers ([pscustomobject]@{Items=@()}) -Firmware $fake -Gpus @()) | Where-Object Area -eq 'Firmware' | Select-Object -First 1
Assert-That ($bios.StateText -eq 'Latest' -and $bios.Action -like 'open:https://www.asus.com/supportonly/*') 'The newest BIOS says Latest.'
# 5.28.9 (H follow-ups, CEO): restore point before an uninstall - "off" only when Windows says so, any other failure in
# plain words (Windows' own text only in the log); the uninstaller started with normal rights is watched through its
# own process handle in a job that lets it run on if YUMRAM closes.
$script:rpLog=New-Object System.Collections.Generic.List[string]
function Write-YumLog { param([string]$Message) $script:rpLog.Add($Message) }
function Test-YumIsElevated { $true }
$script:rpErr=''; $script:rpCount=2
function Get-ComputerRestorePoint { param($ErrorAction) @(1..$script:rpCount) }
function Checkpoint-Computer { param($Description,$RestorePointType,$ErrorAction,$WarningAction) if($script:rpErr){ throw $script:rpErr }; $script:rpCount++ }
Assert-That ((New-YumRestorePoint -Description 'x') -eq 'Restore point made first.') 'Restore point made.'
$script:rpErr='0x8004230F: The shadow copy service could not process the request.'
$t=New-YumRestorePoint -Description 'x'
Assert-That ($t -ceq 'No restore point this time: Windows could not make one.' -and @($script:rpLog | Where-Object { $_ -match 'shadow copy service' }).Count -eq 1) ('A failed restore point in plain words, Windows'' text only in the log (a "service" error is not "off"): {0}' -f $t)
foreach($e in 'System Restore is disabled.','System Restore is turned off by your administrator.','System protection is off for drive C:.'){
    $script:rpErr=$e; $t=New-YumRestorePoint -Description 'x'
    Assert-That ($t -ceq 'No restore point: System Restore is off on this PC.') ('Off: [{0}] -> {1}' -f $e,$t)
}
Remove-Item Function:\Get-ComputerRestorePoint,Function:\Checkpoint-Computer,Function:\Test-YumIsElevated,Function:\Write-YumLog
$sa=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
Assert-That ($sa -match [regex]::Escape("-match '(?i)disabled|turned off|is off'") -and $sa -notmatch 'disabled\|service') 'The driver restore point uses the same "off" words.'
$un=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1'))
Assert-That ($un -match 'Start-YumAsDesktopUser [^\r\n]*-InJob' -and $un -match '\$run\.LetRunOnClose\(\)' -and $un -notmatch 'Get-Process -Id \$dpid') 'The normal-rights uninstaller is watched through its own handle, not Get-Process -Id.'
$pg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
Assert-That ($pg.Contains("'Asking Windows for a restore point before uninstalling" + [char]0x2026 + "'") -and $pg -match "YumStart\.JobRun'\)\{ \`$r\.Process\.Dispose\(\)") 'The page says it asks Windows, and lets go of the handle once the uninstaller ended.'
. (Join-Path $repoRoot 'Core\StartupDelay.ps1'); Add-YumDesktopUserType
$cmdExe=Join-Path $env:windir 'System32\cmd.exe'
$keep=[YumStart.DesktopUser]::StartInJob($cmdExe,'/d /c ping -n 4 127.0.0.1 >nul',$null,$true,$false); $kpid=$keep.Pid
$keep.LetRunOnClose(); Start-Sleep -Milliseconds 200; Assert-That (-not $keep.HasExited) 'The uninstaller runs.'
$keep.Dispose(); Start-Sleep -Milliseconds 300
Assert-That ($keep.HasExited -and $null -ne (Get-Process -Id $kpid -ErrorAction SilentlyContinue)) 'Letting go of the handle (as when YUMRAM closes) leaves the uninstaller running.'
$ctl=[YumStart.DesktopUser]::StartInJob($cmdExe,'/d /c ping -n 4 127.0.0.1 >nul',$null,$true,$false); $cpid=$ctl.Pid
$ctl.Dispose(); Start-Sleep -Milliseconds 300
Assert-That ($null -eq (Get-Process -Id $cpid -ErrorAction SilentlyContinue)) 'Without LetRunOnClose the job ends its programs (the Update all run keeps that).'
Write-Host 'Release5273Test passed (leftovers of removed programs, tasks and startup entries, file counts, disk space, every drive, BIOS, restore point and uninstaller handle).'
