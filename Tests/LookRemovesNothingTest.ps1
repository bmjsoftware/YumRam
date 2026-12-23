#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3): "Nothing is removed until you choose" (Find duplicates, tidy up, leftovers of removed programs) and
# "Measuring every category - nothing is removed" (Disk cleanup). Tests\promises.txt names this test next to them.
# A made-up user folder full of things each search finds. Every search runs, and each must find something. After every one
# of them the whole folder is compared: same files, same folders, same content, same dates. Then "remove" with nothing ticked.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-look-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$sh=New-Object -ComObject WScript.Shell; $l=$sh.CreateShortcut((Join-Path $tmp 'p.lnk')); $l.TargetPath=$tmp; $l.Save(); $tmp=[string]$sh.CreateShortcut((Join-Path $tmp 'p.lnk')).TargetPath; [IO.File]::Delete((Join-Path $tmp 'p.lnk'))   # the long form of the path (GitHub's is short)
$old=@{}; foreach($n in 'APPDATA','LOCALAPPDATA','ProgramData','USERPROFILE'){ $old[$n]=[Environment]::GetEnvironmentVariable($n) }
$oldDir=$script:Yum.ConfigDirectory; $oldFile=$script:Yum.ConfigFile; $cfg=$tmp+'-cfg'
# Everything under the made-up folder in one text: folders, files, dates, content.
function Get-Everything{
    $s=[Security.Cryptography.SHA256]::Create()
    try{ return (@([IO.Directory]::GetFileSystemEntries($tmp,'*','AllDirectories') | Sort-Object | ForEach-Object { if([IO.File]::Exists($_)){ '{0}|{1}|{2}' -f $_,[IO.File]::GetLastWriteTimeUtc($_).Ticks,[BitConverter]::ToString($s.ComputeHash([IO.File]::ReadAllBytes($_))) }else{ $_+'|folder' } }) -join "`n") }finally{ $s.Dispose() }
}
function Test-Same([string]$After,[int]$Found){ Assert-That ($Found -gt 0) "$After found something (else this proves nothing)."; Assert-That ((Get-Everything) -ceq $script:Before) "$After removed or changed nothing."; Write-Host ("OK: {0}: {1} found, nothing removed" -f $After,$Found) }
try{
    New-Item -ItemType Directory -Path $cfg | Out-Null; $script:Yum.ConfigDirectory=$cfg; $script:Yum.ConfigFile=Join-Path $cfg 'config.json'
    $u=Join-Path $tmp 'Users\me'; $env:USERPROFILE=$u; $env:APPDATA=Join-Path $u 'AppData\Roaming'; $env:LOCALAPPDATA=Join-Path $u 'AppData\Local'; $env:ProgramData=Join-Path $cfg 'ProgramData'   # Windows itself puts a cache there
    $long=(Get-Date).AddDays(-900)
    $put={ param([string]$File,[int]$KB=1) New-Item -ItemType Directory -Path (Split-Path $File) -Force | Out-Null; $b=New-Object byte[] ($KB*1KB); (New-Object Random 5).NextBytes($b); [IO.File]::WriteAllBytes($File,$b); $i=[IO.FileInfo]::new($File); $i.CreationTime=$long; $i.LastWriteTime=$long }
    foreach($b in 'Google\Chrome\User Data\Default','Microsoft\Edge\User Data\Default'){ foreach($c in 'Cache','Code Cache','GPUCache'){ & $put (Join-Path $env:LOCALAPPDATA "$b\$c\junk.bin") } }
    & $put (Join-Path $env:LOCALAPPDATA 'CrashDumps\a.dmp'); & $put (Join-Path $env:LOCALAPPDATA 'Temp\old.tmp')
    $docs=Join-Path $tmp 'Mine'; foreach($f in 'photo.jpg','copies\photo (2).jpg','copies\photo (3).jpg'){ & $put (Join-Path $docs $f) 2048 }
    New-Item -ItemType Directory -Path (Join-Path $docs 'empty\deeper') -Force | Out-Null
    $menu=Join-Path $tmp 'Menu'; New-Item -ItemType Directory -Path $menu | Out-Null; $k=$sh.CreateShortcut((Join-Path $menu 'Gone App.lnk')); $k.TargetPath=(Join-Path $tmp 'nowhere\gone.exe'); $k.Save()
    $prog=Join-Path $tmp 'Programs'; $data=Join-Path $tmp 'Data'; & $put (Join-Path $prog 'Zorbly Old Tool\readme.txt'); & $put (Join-Path $data 'Blorpo Games\save1.dat'); New-Item -ItemType Directory -Path (Join-Path $prog 'Emptyo') | Out-Null
    foreach($d in (Join-Path $prog 'Zorbly Old Tool'),(Join-Path $prog 'Emptyo'),(Join-Path $data 'Blorpo Games')){ $i=[IO.DirectoryInfo]::new($d); $i.CreationTime=$long; $i.LastWriteTime=$long }

    # Disk cleanup: only the categories whose folders lie in the made-up user folder; the measuring is the same for all.
    $all=${function:Get-YumDiskJunkCategories}
    function Get-YumDiskJunkCategories { @(& $all) | Where-Object { $r=@($_.Roots | Where-Object { $_ }); $r.Count -and @($r | Where-Object { -not ([string]$_).StartsWith($tmp+'\',[StringComparison]::OrdinalIgnoreCase) }).Count -eq 0 } }
    [void]@(Get-YumDiskJunkCategories)
    $script:Before=Get-Everything
    $m=@(Measure-YumDiskJunk); Test-Same 'Disk cleanup, measuring' ([int](($m | Measure-Object Files -Sum).Sum))
    $g=@(Find-YumDuplicateFiles -Path @($docs)); Test-Same 'Find duplicates' $g.Count
    $e=@(Find-YumEmptyFolders -Path $docs); Test-Same 'Empty folders' $e.Count
    $s=@(Find-YumBrokenShortcuts -Folders @($menu)); Test-Same 'Broken shortcuts' $s.Count
    $o=@(Find-YumOrphanLeftovers -Programs @() -Roots @(@{P=$prog;Kind='Program'},@{P=$data;Kind='Data'}) -MenuFolders @($menu) -NoSystem); Test-Same 'Leftovers of removed programs' $o.Count
    $one=[pscustomobject]@{Name='Zorbly Old Tool';Publisher='';InstallLocation=(Join-Path $prog 'Zorbly Old Tool');Kind='Desktop';RegistryPath='HKCU:\Fake';KeyName='Fake';DisplayIcon='';UninstallString=''}
    $p=@(Find-YumProgramLeftovers -Program $one -OtherPrograms @()); Test-Same 'Leftovers of one program' $p.Count

    # The window as it is used: Search is pressed, the ticks are only a proposal.
    $w=Show-YumDuplicatesWindow -NoShow; $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=$docs; $it.Tag=[pscustomobject]@{Label=$docs;Paths=@($docs);Kind='Folder'}; $w.Ui.Where.Items.Insert(1,$it); $w.Ui.Where.SelectedIndex=1
    $w.Ui.Scan.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $sw=[Diagnostics.Stopwatch]::StartNew()
    do{ $f=New-Object Windows.Threading.DispatcherFrame; $t=New-Object Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(100); $t.Tag=$f; $t.Add_Tick({param($s,$e) $s.Stop(); $s.Tag.Continue=$false }); $t.Start(); [Windows.Threading.Dispatcher]::PushFrame($f); Assert-That ($sw.Elapsed.TotalSeconds -lt 90) 'The window finished in time.' }while($w.Busy)
    Test-Same 'The duplicates window, Search pressed' @($w.Rows).Count
    foreach($r in @($w.Rows)){ $r.Selected=$false }
    $d=Remove-YumDuplicateCopies -Rows @($w.Rows) -NoRecycleBin; Assert-That ($d.Removed -eq 0) 'Nothing ticked: nothing removed.'; Test-Same 'Remove with nothing ticked' @($w.Rows).Count
    $w.Window.Close()
    # A button that opens the folder opens it, and that's all.
    $page=[IO.File]::ReadAllText((Join-Path $repo 'UI\DiskCleanupPage.ps1')); $open=[regex]::Match($page,'(?s)\$ui\.OpenFolder\.Add_Click\(\{.*?\}catch\{\} \}\)').Value
    Assert-That ($open.Length -gt 0 -and $open -notmatch '(?i)Remove-|Delete|Invoke-YumDiskCleanup|Move-Yum') '"Look in the folder first" only opens the folder.'
    'LookRemovesNothingTest passed.'
}finally{
    foreach($n in $old.Keys){ [Environment]::SetEnvironmentVariable($n,$old[$n]) }
    $script:Yum.ConfigDirectory=$oldDir; $script:Yum.ConfigFile=$oldFile
    foreach($x in $tmp,$cfg){ Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue }
}
