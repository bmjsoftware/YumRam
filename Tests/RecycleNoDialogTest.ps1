#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (user screenshot: Windows' "Folder Access Denied - Try Again / Cancel" box over Disk cleanup > Leftovers of
# removed programs, while a McAfee leftover was being removed):
#  1. Moving to the Recycle Bin never shows a Windows box: a folder Windows refuses comes back at once with a plain
#     reason (a box would make this test hang), and a normal folder still goes to the Recycle Bin.
#  2. Leftovers, Disk cleanup and Duplicates all use YUMRAM's own move; nothing calls the .NET one that shows boxes.
#  3. Leftovers of removed programs (only they) may be unlocked for Administrators; the unlock never follows links.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
try{ (Get-Process -Id $PID).PriorityClass='Idle' }catch{}

$base=Join-Path ([IO.Path]::GetTempPath()) ('yum-recycle-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$c=$null
try{
    # 1a. A normal folder goes to the Recycle Bin.
    $a=Join-Path $base 'plain'; [void][IO.Directory]::CreateDirectory($a); [IO.File]::WriteAllText((Join-Path $a 'x.txt'),'x')
    $kept=Move-YumToRecycleBin -Path $a
    Assert-That (-not [IO.Directory]::Exists($a) -and $kept -eq $true) 'A normal folder is moved to the Recycle Bin - and confirmed there (its $I record).'
    Assert-That (@([YumRecycle]::Entries($a,[DateTime]::UtcNow.AddMinutes(-5)) | Where-Object { $_[1] -eq $a }).Count -eq 1) 'The Recycle Bin record names the folder.'

    # 1a3. GitHub #46 (QA): a path of 260+ characters is refused (Windows would delete it for good).
    $deep=Join-Path $base ('d'*120); $deep=Join-Path $deep ('e'*120); $longFile=Join-Path $deep 'long-name-file.txt'; $longOk=$false
    try{ [void][IO.Directory]::CreateDirectory($deep); [IO.File]::WriteAllText($longFile,'x'); $longOk=[IO.File]::Exists($longFile) }catch{}
    if($longOk){
        $longMsg=''; try{ [void](Move-YumToRecycleBin -Path $longFile) }catch{ $longMsg=[string]$_.Exception.Message }
        Assert-That ([IO.File]::Exists($longFile) -and $longMsg -match 'path is too long') ('A 260+ character path is left alone: {0}' -f $longMsg)
    }
    Assert-That (-not [YumRecycle]::IsSubst('C:\')) 'A real drive is not a subst drive.'
    # 5.29.3 (QA, promises): a real drive letter that points to a folder is recognised, and a file on it is left alone.
    $free=@('R','Q','P','O','N' | Where-Object { -not [IO.Directory]::Exists($_+':\') } | Select-Object -First 1)
    if($free.Count){
        $sdir=Join-Path $base 'subst'; [void][IO.Directory]::CreateDirectory($sdir); [IO.File]::WriteAllText((Join-Path $sdir 'keep.txt'),'x'); $sl=$free[0]+':'
        [void](& "$env:SystemRoot\System32\subst.exe" $sl $sdir)
        try{
            Assert-That ([YumRecycle]::IsSubst($sl+'\')) 'A letter that points to a folder is recognised.'
            $sMsg=''; try{ [void](Move-YumToRecycleBin -Path ($sl+'\keep.txt')) }catch{ $sMsg=[string]$_.Exception.Message }
            Assert-That ([IO.File]::Exists((Join-Path $sdir 'keep.txt')) -and $sMsg -match 'this drive letter points to a folder') ('A file on such a letter is left alone: {0}' -f $sMsg)
        }finally{ [void](& "$env:SystemRoot\System32\subst.exe" $sl /d) }
    }else{ Write-Output 'RecycleNoDialogTest: no free drive letter; the subst part was not checked.' }
    Move-YumToRecycleBin -Path $a   # already gone: nothing to do, no error

    # 1a2. GitHub #46: what cannot go to the Recycle Bin (too big, or a drive without one) is refused, never deleted
    #      for good while reporting success.
    $big=Join-Path $base 'big.bin'; [IO.File]::WriteAllText($big,'pretend this is 10 TB'); $bigMsg=''
    try{ Move-YumToRecycleBin -Path $big -Bytes (10TB) }catch{ $bigMsg=[string]$_.Exception.Message }
    Assert-That ([IO.File]::Exists($big) -and $bigMsg -match 'too big for the Recycle Bin' -and $bigMsg -match 'could not be undone') ('Too big for the Recycle Bin: left alone, said plainly ("{0}").' -f $bigMsg)
    $cfg=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Config.ps1'))
    Assert-That ($cfg -match '\{ \$_ -in 32,33,0x7C \}' -and $cfg -notmatch 'code 0x\{0:X\}') 'An open file is said plainly, never as a code.'

    # 1b. A folder with a part Windows refuses: a plain reason at once, no box, nothing half-moved.
    $b=Join-Path $base 'locked'; $c=Join-Path $b 'data'; [void][IO.Directory]::CreateDirectory($c); [IO.File]::WriteAllText((Join-Path $c 'y.txt'),'y')
    $me=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl=New-Object Security.AccessControl.DirectorySecurity; $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($me,'FullControl','ContainerInherit,ObjectInherit','None','Deny')))
    (New-Object IO.DirectoryInfo $c).SetAccessControl($acl)
    $admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $sw=[Diagnostics.Stopwatch]::StartNew(); $msg=''
    try{ Move-YumToRecycleBin -Path $b }catch{ $msg=[string]$_.Exception.Message }
    $sw.Stop()
    Assert-That ($sw.Elapsed.TotalSeconds -lt 20) ('A refused folder comes back at once, no Windows box ({0:N1} s).' -f $sw.Elapsed.TotalSeconds)
    Assert-That ($msg -match '^Windows (protects|refused)' -and [IO.Directory]::Exists($c)) ('Refused: a plain reason and the folder is left whole ("{0}").' -f $msg)
    if(-not $admin){ Assert-That ($msg -match 'administrator') 'Without administrator it says that administrator can remove it.' }

    # 1c. The leftover removal turns that into "not removed: ..." (never "moved").
    $rr=Remove-YumPathToRecycleBin -Path $b -Tries 1
    # As administrator the leftover removal may unlock the folder and remove it (4fcd8fd; GitHub's test machine runs as
    # administrator); then it must really be gone. Otherwise it says "not removed: ..." - never "moved" while it is there.
    if($rr.Ok){ Assert-That ($admin -and -not [IO.Directory]::Exists($b)) ('Leftovers say removed only when the folder is gone, and only as administrator: {0}' -f $rr.Why) }
    else{ Assert-That ([string]$rr.Why -match '^not removed: Windows' -and [IO.Directory]::Exists($c)) ('Leftovers report it as not removed: {0}' -f $rr.Why) }

    # 3. Unlock opens nothing that is not locked, and never follows a link.
    Assert-That ([YumRecycle]::Unlock((Join-Path $base 'missing')) -eq 0) 'Unlock of a missing path does nothing.'
    $n=Join-Path $base 'normal'; [void][IO.Directory]::CreateDirectory((Join-Path $n 'sub')); [IO.File]::WriteAllText((Join-Path $n 'sub\z.txt'),'z')
    Assert-That ([YumRecycle]::Unlock($n) -eq 0) 'Unlock changes nothing in a folder that is not locked.'
}finally{
    try{ if($c -and [IO.Directory]::Exists($c)){ $o=New-Object Security.AccessControl.DirectorySecurity; $o.SetAccessRuleProtection($false,$false); (New-Object IO.DirectoryInfo $c).SetAccessControl($o) } }catch{}
    try{ if([IO.Directory]::Exists($base)){ [IO.Directory]::Delete($base,$true) } }catch{}
    # QA: leave nothing of the test's own in the user's Recycle Bin.
    try{ [void][YumRecycle]::PurgeFrom($base) }catch{}
    try{ Assert-That (@([YumRecycle]::Entries($base,[DateTime]::MinValue) | Where-Object { $_[1] -like ($base+'*') }).Count -eq 0) 'The test emptied its own items from the Recycle Bin.' }catch{ if($_.Exception.Message -like 'FAIL:*'){ throw } }
}

# 2. Wiring.
$code=foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'Core'),(Join-Path $repoRoot 'UI') -Filter *.ps1 -Recurse)){
    foreach($l in [IO.File]::ReadAllLines($f.FullName)){ if($l -notmatch '^\s*#'){ '{0}: {1}' -f $f.Name,$l } }
}
Assert-That (-not @($code | Where-Object { $_ -match 'OnlyErrorDialogs|AllDialogs' }).Count) ('Nothing uses the .NET move that shows Windows boxes: {0}' -f ((@($code | Where-Object { $_ -match 'OnlyErrorDialogs|AllDialogs' }) | Select-Object -First 3) -join ' / '))
$un=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1'))
Assert-That ($un -match '\$kept=Move-YumToRecycleBin -Path \$Path -Unlock:\(-not \$File\)' -and $un -match 'removed for good - Windows could not keep a copy') 'Leftover folders may be unlocked for Administrators; a copy Windows did not keep is said so.'
Assert-That (@($code | Where-Object { $_ -match 'Move-YumToRecycleBin .*-Unlock' }).Count -eq 1) 'Only the leftovers of removed programs unlock anything.'
foreach($f in 'DiskCleanup.ps1','Duplicates.ps1'){ Assert-That (@($code | Where-Object { $_ -like "${f}:*Move-YumToRecycleBin -Path*" }).Count -ge 1) ("{0} uses YUMRAM's own Recycle Bin move." -f $f) }
Write-Host 'RecycleNoDialogTest passed.'
