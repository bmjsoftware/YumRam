#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9: the version in Settings > Apps could stay stale after an update - when the write failed, an empty catch hid
# why. Checked here:
#  - the launcher's SetAppsVersion sets the version, says why when it cannot (the error is logged, never swallowed) and
#    leaves an entry of another folder alone; an update made by the launcher sets it;
#  - YUMRAM's own start (Sync-YumAppsEntryVersion) does the same, before the administrator relaunch, so both the first
#    instance and the administrator one write it; only DisplayVersion ever changes;
#  - Setup writes the package's own VERSION.
# HKEY_CURRENT_USER is redirected (RegOverridePredefKey) to a throw-away key for the whole check, so the PC's real Apps
# entry is never read for writing or changed; the test stops before writing anything if the redirection fails.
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
public static class YumAppsEntryTestHkcu {
    [DllImport("advapi32.dll")] public static extern int RegOverridePredefKey(IntPtr hKey, IntPtr hNewHKey);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] public static extern int RegOpenKeyEx(IntPtr hKey, string subKey, int options, int sam, out IntPtr result);
    [DllImport("advapi32.dll")] public static extern int RegCloseKey(IntPtr hKey);
    // HKEY_CURRENT_USER is (HKEY)(ULONG_PTR)(LONG)0x80000001 - sign-extended on 64-bit.
    public static readonly IntPtr Hkcu = new IntPtr(unchecked((int)0x80000001));
}
'@

$entryPath='Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
$readReal={ $r=$null; $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($entryPath); if($k){ try{ $r=[string]$k.GetValue('DisplayVersion','') }finally{ $k.Close() } }; $r }
$realBefore=& $readReal
$t=Join-Path $env:TEMP ('yum-appsver-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $t | Out-Null
$base='Software\YUMRAM-test-appsver-'+[guid]::NewGuid().ToString('N')
[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($base).Close()
$h=[IntPtr]::Zero; $redirected=$false
try{
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if(-not (Test-Path -LiteralPath $csc)){ $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
    # The launcher's code as a library that is only loaded and called here - nothing in this test starts a built program.
    $lib=Join-Path $t 'launcher.dll'
    $o=& $csc /nologo /target:library ('/out:'+$lib) /reference:System.Windows.Forms.dll /reference:System.Management.dll /reference:System.IO.Compression.dll (Join-Path $repoRoot 'Launcher\YumramLauncher.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
    Assert-That ($LASTEXITCODE -eq 0) ('The launcher compiles: '+(($o | Out-String).Trim()))
    $asm=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($lib)); $L=$asm.GetType('YumramLauncher'); $nps=[Reflection.BindingFlags]'NonPublic,Public,Static'
    $setM=$L.GetMethod('SetAppsVersion',$nps,$null,[Type[]]@([string],[bool]),$null)
    Assert-That ($null -ne $setM) 'The launcher has SetAppsVersion(string target, bool quietIfOther) that says what it did.'
    $set={ param([string]$Target,[bool]$Quiet) try{ return [string]$setM.Invoke($null,@($Target,$Quiet)) }catch [Reflection.TargetInvocationException]{ throw $_.Exception.InnerException } }

    # Redirect HKEY_CURRENT_USER to the throw-away key; stop before writing anything if that fails.
    Assert-That ([YumAppsEntryTestHkcu]::RegOpenKeyEx([YumAppsEntryTestHkcu]::Hkcu,$base,0,0xF003F,[ref]$h) -eq 0) 'The throw-away key opens.'
    Assert-That ([YumAppsEntryTestHkcu]::RegOverridePredefKey([YumAppsEntryTestHkcu]::Hkcu,$h) -eq 0) 'HKEY_CURRENT_USER is redirected for the test.'
    $redirected=$true
    Assert-That ($null -eq [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($entryPath)) 'The redirected HKEY_CURRENT_USER is the empty throw-away key, not the real one.'

    $inst=Join-Path $t 'Programs\YUMRAM'; $other=Join-Path $t 'Portable\YUMRAM'
    foreach($d in "$inst\App","$other\App"){ New-Item -ItemType Directory $d -Force | Out-Null }
    [IO.File]::WriteAllText("$inst\VERSION","9.9.8`r`n"); [IO.File]::WriteAllText("$inst\App\YUMRAM.ps1",'# installed')
    [IO.File]::WriteAllText("$other\VERSION","9.9.7`r`n"); [IO.File]::WriteAllText("$other\App\YUMRAM.ps1",'# portable')
    $newEntry={ param([string]$Location,[string]$Version)
        $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($entryPath)
        try{ foreach($kv in @(@('DisplayName','YUMRAM'),@('DisplayVersion',$Version),@('InstallLocation',$Location),@('Publisher','YUMRAM contributors'),@('UninstallString',('"{0}\YUMRAM.exe" --uninstall' -f $Location)),@('URLInfoAbout','https://example.invalid/old'))){ $k.SetValue($kv[0],$kv[1]) } }finally{ $k.Close() } }
    $values={ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($entryPath); if(-not $k){ return $null }; try{ $h2=[ordered]@{}; foreach($n in ($k.GetValueNames() | Sort-Object)){ $h2[$n]=[string]$k.GetValue($n) }; return $h2 }finally{ $k.Close() } }
    $instLog={ $p=Join-Path $inst 'YUMRAM.log'; if(Test-Path -LiteralPath $p){ [IO.File]::ReadAllText($p) }else{ '' } }

    # 1. The launcher: a stale entry of its folder gets the folder's version, and that is logged with the process's rights.
    & $newEntry $inst '5.15.7'
    $r=& $set $inst $false
    Assert-That ($r -eq 'set' -and (& $values)['DisplayVersion'] -eq '9.9.8') ('A stale Apps entry gets the installed version (result {0}, entry {1}).' -f $r,(& $values)['DisplayVersion'])
    Assert-That ((& $instLog) -match 'Apps entry: version 5\.15\.7 -> 9\.9\.8 \[(administrator|not administrator), (64|32)-bit\]') ('The change is logged with the process''s rights: '+(& $instLog))
    $before=(& $instLog).Length
    Assert-That ((& $set $inst $false) -eq 'same' -and (& $instLog).Length -eq $before) 'An entry already right is left alone and not logged again.'
    # An entry of another folder is never changed; at a normal start that is quiet, after an update it is logged with both paths.
    & $newEntry $other '5.15.7'; $snap=(& $values | ConvertTo-Json -Compress)
    Assert-That ((& $set $inst $true) -eq 'other folder' -and (& $instLog).Length -eq $before) 'At a normal start, an entry of another folder is left alone without a log line.'
    Assert-That ((& $set $inst $false) -eq 'other folder' -and (& $values | ConvertTo-Json -Compress) -eq $snap) 'After an update, an entry of another folder is still left alone.'
    Assert-That ((& $instLog).Contains(('it points at "{0}", not at "{1}"' -f $other,$inst))) ('The mismatch is logged with both folders: '+(& $instLog))
    # What goes wrong is logged, not swallowed (5.28.8 had catch { }).
    & $newEntry $inst '5.15.7'; Remove-Item -LiteralPath "$inst\VERSION"
    Assert-That ((& $set $inst $false) -eq 'failed' -and (& $values)['DisplayVersion'] -eq '5.15.7') 'A failure is reported as failed.'
    Assert-That ((& $instLog) -match 'Apps entry: could not set the version \(FileNotFoundException: ') ('The failure is logged with its reason: '+(& $instLog))
    [IO.File]::WriteAllText("$inst\VERSION","9.9.8`r`n")
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($entryPath,$false)
    Assert-That ((& $set $inst $false) -eq 'no entry' -and $null -eq (& $values)) 'Without an Apps entry (a portable copy) nothing is created.'
    # The same folder written as a short (8.3) name is the same folder (GitHub's runner: C:\Users\RUNNER~1\...). Checked
    # where the drive keeps short names; on GitHub the temp folder itself is one.
    # Where it has none, the same mismatch is made with a ".\" part (GetFullPath removes it the same way).
    $forms=@((Join-Path $t 'Programs\.\YUMRAM'))
    $short=''; try{ $short=[string](New-Object -ComObject Scripting.FileSystemObject).GetFolder($inst).ShortPath }catch{}
    if($short -and $short -ne $inst){ $forms+=$short }
    foreach($form in $forms){
        & $newEntry $form '5.15.7'
        Assert-That ((& $set $inst $false) -eq 'set' -and (& $values)['DisplayVersion'] -eq '9.9.8') ('An entry with the folder written as {0} is set too.' -f $form)
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($entryPath,$false)
    }
    # Every place the launcher compares the Apps entry's folder uses the same full-path form (the uninstaller's "is this
    # entry ours" check too, or an entry written another way is left behind after an uninstall).
    $lsrc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    $locLines=@(($lsrc -split "`n") | Where-Object { $_ -match 'GetValue\("InstallLocation"' })
    Assert-That ($locLines.Count -ge 2 -and @($locLines | Where-Object { $_ -notmatch 'FullPathKey\(' -and $_ -notmatch '^\s*string loc = ' }).Count -eq 0 -and $lsrc -match 'FullPathKey\(loc\), FullPathKey\(target\)') ('Every InstallLocation compare uses FullPathKey: '+($locLines -join ' | '))
    # 5.28.9 (QA): the same for every other compare against the install folder (install-root.txt of a copy, the folder a
    # running YUMRAM was started from) - or the uninstaller leaves the protected copy behind on a short-vs-long mismatch.
    $eqLines=@(($lsrc -split "`n") | Where-Object { $_ -match 'string\.Equals\([^;]*rootFull' })
    Assert-That ($eqLines.Count -ge 4 -and @($eqLines | Where-Object { $_ -notmatch 'FullPathKey\(rootFull\)' }).Count -eq 0) ('Every compare against the install folder uses FullPathKey: '+(@($eqLines | Where-Object { $_ -notmatch 'FullPathKey\(rootFull\)' }) -join ' | '))
    $isThis=$L.GetMethod('IsThisYumram',$nps)
    foreach($form in $forms){
        $copy=Join-Path $t ('copy'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $copy | Out-Null; [IO.File]::WriteAllText("$copy\install-root.txt",$form)
        Assert-That ([bool]$isThis.Invoke($null,@([string]$form,[string]$inst))) ('A YUMRAM started from {0} is this one.' -f $form)
        Assert-That ([bool]$isThis.Invoke($null,@([string]$copy,[string]$inst))) ('A copy whose install-root.txt says {0} belongs to this one.' -f $form)
    }
    $copy=Join-Path $t ('copy'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $copy | Out-Null; [IO.File]::WriteAllText("$copy\install-root.txt",$other)
    Assert-That (-not [bool]$isThis.Invoke($null,@([string]$copy,[string]$inst))) 'A copy of another folder is not this one.'
    # An update made by the launcher sets the version.
    $stage=Join-Path $t 'staging'; New-Item -ItemType Directory "$stage\App" -Force | Out-Null
    [IO.File]::WriteAllText("$stage\VERSION","9.9.9`r`n"); [IO.File]::WriteAllText("$stage\App\YUMRAM.ps1",'# new'); [IO.File]::WriteAllText("$stage\YUMRAM.exe",'new exe'); [IO.File]::WriteAllText("$inst\YUMRAM.exe",'old exe')
    & $newEntry $inst '5.15.7'
    try{ $rc=$L.GetMethod('ApplyUpdate',$nps).Invoke($null,@([string[]]@('--apply-update',$stage,'--target',$inst,'--wait-pid','0','--no-restart'),[string]$inst)) }catch [Reflection.TargetInvocationException]{ throw $_.Exception.InnerException }
    Assert-That ($rc -eq 0 -and (& $values)['DisplayVersion'] -eq '9.9.9') ('An update made by the launcher sets the Apps version (exit {0}, entry {1}).' -f $rc,(& $values)['DisplayVersion'])

    # 2. YUMRAM's own start: the same, and only DisplayVersion ever changes.
    & $newEntry $inst '5.15.7'; $snap=& $values
    $script:logged.Clear()
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot $inst) -eq 'set') 'YUMRAM''s start sets a stale Apps version.'
    $now=& $values
    Assert-That ($now['DisplayVersion'] -eq '9.9.9') ('The entry shows the installed VERSION: '+$now['DisplayVersion'])
    foreach($n in $snap.Keys){ if($n -ne 'DisplayVersion'){ Assert-That ($now[$n] -eq $snap[$n]) ('Only DisplayVersion changes, not {0}.' -f $n) } }
    Assert-That (@($now.Keys).Count -eq @($snap.Keys).Count) 'No value is added to the Apps entry.'
    Assert-That (@($script:logged | Where-Object { $_ -match '^Apps entry: version 5\.15\.7 -> 9\.9\.9 \[(administrator|not administrator), (64|32)-bit\]\.$' }).Count -eq 1) ('The change is logged once with the rights: '+($script:logged -join ' | '))
    $script:logged.Clear()
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot $inst) -eq 'same' -and $script:logged.Count -eq 0) 'An entry already right is left alone, quietly.'
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot "$inst\") -eq 'same') 'A trailing backslash on the folder does not matter.'
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot (Join-Path $t 'Programs\.\YUMRAM')) -eq 'same') 'The folder written another way (a ".\" part, a short 8.3 name) is the same folder.'
    & $newEntry $other '5.15.7'; $snap=(& $values | ConvertTo-Json -Compress)
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot $inst) -eq 'other folder' -and (& $values | ConvertTo-Json -Compress) -eq $snap) 'An entry of another folder is never changed by YUMRAM''s start.'
    Assert-That (@($script:logged | Where-Object { $_.Contains(('it points at "{0}", not at "{1}"' -f $other,$inst)) }).Count -eq 1) ('The mismatch is logged with both folders: '+($script:logged -join ' | '))
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot (Join-Path $t 'nowhere')) -eq 'no version') 'A folder without VERSION changes nothing.'
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($entryPath,$false)
    Assert-That ((Sync-YumAppsEntryVersion -InstallRoot $inst) -eq 'no entry' -and $null -eq (& $values)) 'Without an Apps entry nothing is created.'
}finally{
    if($redirected){ [void][YumAppsEntryTestHkcu]::RegOverridePredefKey([YumAppsEntryTestHkcu]::Hkcu,[IntPtr]::Zero) }
    if($h -ne [IntPtr]::Zero){ [void][YumAppsEntryTestHkcu]::RegCloseKey($h) }
    try{ [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($base,$false) }catch{}
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
}
Assert-That ((& $readReal) -eq $realBefore) 'The PC''s real Apps entry is untouched.'
Assert-That ($null -eq [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($base)) 'The throw-away key is gone.'

# 3. Where it runs: YUMRAM's start writes it before the administrator relaunch (so both instances do), and Setup writes
# the package's own VERSION.
$mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
$iSync=$mw.IndexOf('[void](Sync-YumAppsEntryVersion)'); $iElev=$mw.IndexOf('if(-not (Start-YumElevated))')
Assert-That ($iSync -gt 0 -and $iElev -gt $iSync) 'YUMRAM''s start keeps the Apps version in step before the administrator relaunch.'
$sc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramSetup.cs'))
Assert-That ($sc -match 'installed = v;' -and $sc -match 'SetValue\("DisplayVersion", installed\)') 'Setup writes the package''s own VERSION.'
$ln=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
Assert-That ($ln -match 'SetAppsVersion\(exeDir, true\);\s*//[^\r\n]*\r?\n\s*return StartYumram\(exeDir\);') 'The launcher''s normal start keeps the Apps version in step.'
'AppsEntryVersionTest passed: the Apps entry follows the installed version (launcher, update, YUMRAM''s start, Setup); failures are logged; other values and the real entry are untouched.'
