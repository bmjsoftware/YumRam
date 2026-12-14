#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9: the right-click entries' name was only written when the option was switched, so a menu turned on before
# 5.27.8 still said "Scan with YUMRAM (ClamAV)". At start, Repair-YumRightClickNames gives an existing entry of THIS
# YUMRAM the current name and icon; it never creates an entry and leaves another copy's entries alone. "Shred with
# YUMRAM" gets the same check.
# HKEY_CURRENT_USER is redirected (RegOverridePredefKey) to a throw-away key for the whole check, so this PC's
# right-click menu is never changed; the test stops before writing anything if the redirection fails.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$script:logged=New-Object System.Collections.ArrayList
function Write-YumLog { param([Parameter(Position=0)]$Message) [void]$script:logged.Add([string]$Message) }

Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class YumRightClickTestHkcu {
    [DllImport("advapi32.dll")] public static extern int RegOverridePredefKey(IntPtr hKey, IntPtr hNewHKey);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] public static extern int RegOpenKeyEx(IntPtr hKey, string subKey, int options, int sam, out IntPtr result);
    [DllImport("advapi32.dll")] public static extern int RegCloseKey(IntPtr hKey);
    // HKEY_CURRENT_USER is (HKEY)(ULONG_PTR)(LONG)0x80000001 - sign-extended on 64-bit.
    public static readonly IntPtr Hkcu = new IntPtr(unchecked((int)0x80000001));
}
'@

$scanKeys=@($script:YumScanMenuKeys); $shredKeys=@($script:YumShredMenuKeys)
Assert-That ($scanKeys.Count -eq 3 -and $shredKeys.Count -eq 2) 'The scan menu has 3 entries (files, folders, drives) and the shred menu 2.'
$t=Join-Path $env:TEMP ('yum-rightclick-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $t | Out-Null
$base='Software\YUMRAM-test-rightclick-'+[guid]::NewGuid().ToString('N')
[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($base).Close()
$oldInstallRoot=$script:Yum['InstallRoot']
$h=[IntPtr]::Zero; $redirected=$false
try{
    $inst=Join-Path $t 'Programs\YUMRAM'; $other=Join-Path $t 'Portable\YUMRAM'
    foreach($d in $inst,$other){ New-Item -ItemType Directory $d -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $d 'YUMRAM.exe'),'exe') }
    $exe=Join-Path $inst 'YUMRAM.exe'; $otherExe=Join-Path $other 'YUMRAM.exe'
    $script:Yum['InstallRoot']=$inst

    Assert-That ([YumRightClickTestHkcu]::RegOpenKeyEx([YumRightClickTestHkcu]::Hkcu,$base,0,0xF003F,[ref]$h) -eq 0) 'The throw-away key opens.'
    Assert-That ([YumRightClickTestHkcu]::RegOverridePredefKey([YumRightClickTestHkcu]::Hkcu,$h) -eq 0) 'HKEY_CURRENT_USER is redirected for the test.'
    $redirected=$true
    Assert-That ($null -eq [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Classes')) 'The redirected HKEY_CURRENT_USER is the empty throw-away key.'

    $hk=[Microsoft.Win32.Registry]::CurrentUser
    $make={ param([string]$Key,[string]$Name,[string]$Command,[string]$Icon)
        $k=$hk.CreateSubKey($Key); try{ $k.SetValue('MUIVerb',$Name); if($Icon){ $k.SetValue('Icon',$Icon) } }finally{ $k.Close() }
        if($Command){ $c=$hk.CreateSubKey($Key+'\command'); try{ $c.SetValue('',$Command) }finally{ $c.Close() } } }
    $read={ param([string]$Key,[string]$Value) $k=$hk.OpenSubKey($Key); if(-not $k){ return $null }; try{ return [string]$k.GetValue($Value,'') }finally{ $k.Close() } }
    $wipe={ try{ $hk.DeleteSubKeyTree('Software\Classes',$false) }catch{} }

    # 1. Entries made before 5.27.8 by this YUMRAM: the scan entries get the new name and icon; the commands stay.
    foreach($p in $scanKeys){ & $make $p 'Scan with YUMRAM (ClamAV)' ('"{0}" --scan "%1"' -f $exe) '"C:\old\clamscan.exe",0' }
    foreach($p in $shredKeys){ & $make $p 'Shred with YUMRAM' ('"{0}" --shred "%1"' -f $exe) ('"{0}",0' -f $exe) }
    $script:logged.Clear()
    $done=@(Repair-YumRightClickNames)
    Assert-That ($done.Count -eq 3 -and @($done | Where-Object { $scanKeys -notcontains $_ }).Count -eq 0) ('All three scan entries are renamed (renamed: {0}).' -f ($done -join ', '))
    foreach($p in $scanKeys){
        Assert-That ((& $read $p 'MUIVerb') -eq 'Scan with YUMRAM') ('{0} says "Scan with YUMRAM": {1}' -f $p,(& $read $p 'MUIVerb'))
        Assert-That ((& $read $p 'Icon') -eq ('"{0}",0' -f $exe)) ('{0} shows YUMRAM''s icon.' -f $p)
        Assert-That ((& $read ($p+'\command') '') -eq ('"{0}" --scan "%1"' -f $exe)) ('{0} keeps its command.' -f $p)
    }
    Assert-That (@($script:logged | Where-Object { $_ -match '^Right-click entry renamed: "Scan with YUMRAM \(ClamAV\)" -> "Scan with YUMRAM" \(' }).Count -eq 3) ('Each rename is logged: '+($script:logged -join ' | '))
    foreach($p in $shredKeys){ Assert-That ((& $read $p 'MUIVerb') -eq 'Shred with YUMRAM') 'A shred entry with the right name is left as it is.' }
    # 2. Running again changes and logs nothing.
    $script:logged.Clear()
    Assert-That (@(Repair-YumRightClickNames).Count -eq 0 -and $script:logged.Count -eq 0) 'Entries already right are left alone, quietly.'
    # 3. The shred entries get the same check.
    & $make $shredKeys[0] 'Shred (old name)' ('"{0}" --shred "%1"' -f $exe) ''
    $done=@(Repair-YumRightClickNames)
    Assert-That ($done.Count -eq 1 -and $done[0] -eq $shredKeys[0] -and (& $read $shredKeys[0] 'MUIVerb') -eq 'Shred with YUMRAM' -and (& $read $shredKeys[0] 'Icon') -eq ('"{0}",0' -f $exe)) 'A shred entry with an old name is renamed too.'
    # 4. Another copy's entries are never touched; neither is an entry without a command.
    & $wipe
    foreach($p in $scanKeys){ & $make $p 'Scan with YUMRAM (ClamAV)' ('"{0}" --scan "%1"' -f $otherExe) '"C:\old\clamscan.exe",0' }
    & $make $shredKeys[0] 'Shred (old name)' '' ''
    Assert-That (@(Repair-YumRightClickNames).Count -eq 0) 'Entries of another copy are left alone.'
    foreach($p in $scanKeys){ Assert-That ((& $read $p 'MUIVerb') -eq 'Scan with YUMRAM (ClamAV)' -and (& $read $p 'Icon') -eq '"C:\old\clamscan.exe",0') ('{0} of another copy is unchanged.' -f $p) }
    Assert-That ((& $read $shredKeys[0] 'MUIVerb') -eq 'Shred (old name)') 'An entry without a command is unchanged.'
    # 4b. Folder boundary: YUMRAM sits in <root>\YUMRAM; a copy in a folder next to it whose name only STARTS the same
    # (<root>\YUMRAM-old, <root>\YUMRAMX) is another copy - quoted or not. In the same run this YUMRAM's own entry is
    # renamed, so the check is live (a function that renamed nothing would not pass).
    & $wipe
    $root=Split-Path -Parent $inst; $nearExe=@()
    foreach($n in 'YUMRAM-old','YUMRAMX'){ $d=Join-Path $root $n; New-Item -ItemType Directory $d -Force | Out-Null; $x=Join-Path $d 'YUMRAM.exe'; [IO.File]::WriteAllText($x,'exe'); $nearExe+=$x }
    Assert-That ($nearExe[0].StartsWith($inst,[StringComparison]::OrdinalIgnoreCase) -and $nearExe[1].StartsWith($inst,[StringComparison]::OrdinalIgnoreCase)) 'The near folders'' paths start with this YUMRAM''s folder (the boundary case).'
    $near=@(
        @($scanKeys[1],('"{0}" --scan "%1"' -f $nearExe[0])),
        @($scanKeys[2],('"{0}" --scan "%1"' -f $nearExe[1])),
        @($shredKeys[0],('{0} --shred "%1"' -f $nearExe[0])),
        @($shredKeys[1],('{0} --shred "%1"' -f $nearExe[1])))
    & $make $scanKeys[0] 'Scan with YUMRAM (ClamAV)' ('"{0}" --scan "%1"' -f $exe) ''
    foreach($n in $near){ & $make $n[0] 'Old name' $n[1] '"C:\old\near.exe",0' }
    $done=@(Repair-YumRightClickNames)
    Assert-That ($done.Count -eq 1 -and $done[0] -eq $scanKeys[0] -and (& $read $scanKeys[0] 'MUIVerb') -eq 'Scan with YUMRAM') ('Only this YUMRAM''s own entry is renamed, not those in YUMRAM-old or YUMRAMX (renamed: {0}).' -f ($done -join ', '))
    foreach($n in $near){ Assert-That ((& $read $n[0] 'MUIVerb') -eq 'Old name' -and (& $read $n[0] 'Icon') -eq '"C:\old\near.exe",0') ('{0} ({1}) of a folder whose name only starts the same is unchanged.' -f $n[0],$n[1]) }
    # 5. An entry written without quotes around this YUMRAM.exe still counts as this YUMRAM's.
    & $wipe
    & $make $scanKeys[1] 'Scan with YUMRAM (ClamAV)' ('{0} --scan "%1"' -f $exe) ''
    Assert-That (@(Repair-YumRightClickNames).Count -eq 1 -and (& $read $scanKeys[1] 'MUIVerb') -eq 'Scan with YUMRAM') 'An unquoted command of this YUMRAM counts too.'
    # 6. Nothing is ever created.
    & $wipe
    Assert-That (@(Repair-YumRightClickNames).Count -eq 0 -and $null -eq $hk.OpenSubKey('Software\Classes')) 'With the menu off, no right-click entry is created.'
}finally{
    if($redirected){ [void][YumRightClickTestHkcu]::RegOverridePredefKey([YumRightClickTestHkcu]::Hkcu,[IntPtr]::Zero) }
    if($h -ne [IntPtr]::Zero){ [void][YumRightClickTestHkcu]::RegCloseKey($h) }
    try{ [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($base,$false) }catch{}
    $script:Yum['InstallRoot']=$oldInstallRoot
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
}
Assert-That ($null -eq [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($base)) 'The throw-away key is gone.'

# 7. YUMRAM's start runs it in the instance that stays open (after the single-instance check).
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
$iOne=$mw.IndexOf('if(-not (Test-YumSingleInstance))'); $iFix=$mw.IndexOf('[void](Repair-YumRightClickNames)')
Assert-That ($iOne -gt 0 -and $iFix -gt $iOne) 'YUMRAM''s start renames old right-click entries after the single-instance check.'
'RightClickNamesTest passed: old right-click names ("Scan with YUMRAM (ClamAV)") of this YUMRAM are renamed at start; other copies (also in a folder whose name only starts the same), entries without a command and a menu that is off are left alone.'
