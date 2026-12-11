#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.8: file shredder - shreds files and folders in a temp folder, refuses Windows / programs / drives / main folders,
# and is wired into the Disk Cleanup page, the right-click menu and the launcher.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-shred-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory "$tmp\keep","$tmp\sub\deep" | Out-Null
try{
    # 1. Refusals (pure path logic).
    foreach($p in 'C:\',$env:windir,(Join-Path $env:windir 'notepad.exe'),$env:ProgramFiles,$env:ProgramData,$env:USERPROFILE,[Environment]::GetFolderPath('Desktop'),(Join-Path $env:USERPROFILE 'Downloads'),[string]$script:Yum.Root,(Join-Path ([string]$script:Yum.Root) 'App\YUMRAM.ps1'),'\\server\share\x.txt','',"$tmp\missing.txt"){
        Assert-That ([bool](Get-YumShredRefusal -Path $p)) ("Must refuse: '{0}'" -f $p)
    }
    'a' | Set-Content "$tmp\ok.txt"
    Assert-That (-not (Get-YumShredRefusal -Path "$tmp\ok.txt")) ('A normal file may be shredded: {0}' -f (Get-YumShredRefusal -Path "$tmp\ok.txt"))
    Assert-That (-not (Get-YumShredRefusal -Path "$tmp\sub")) 'A normal folder may be shredded.'

    # 2. One file: gone, read-only is no obstacle, size counted.
    [IO.File]::WriteAllText("$tmp\secret.txt",'PASSWORD=hunter2'); (Get-Item "$tmp\secret.txt").IsReadOnly=$true
    $r=Remove-YumShredFile -Path "$tmp\secret.txt"
    Assert-That ($r.Ok -and $r.Bytes -eq 16 -and -not (Test-Path "$tmp\secret.txt")) ('One file shredded: {0}' -f $r.Message)
    Assert-That (@(Get-ChildItem $tmp -Filter *.tmp -Force).Count -eq 0) 'No renamed leftover remains.'

    # 3. A file open in another program is reported, not lost.
    $lock=[IO.File]::Open("$tmp\ok.txt",'Open','Read','None')
    try{ $r=Remove-YumShredFile -Path "$tmp\ok.txt"; Assert-That (-not $r.Ok -and $r.Message -match 'open in another program' -and (Test-Path "$tmp\ok.txt")) ('Locked file: {0}' -f $r.Message) } finally { $lock.Dispose() }

    # 4. A folder with sub-folders, a big file and a junction: everything inside goes, the junction target stays.
    [IO.File]::WriteAllBytes("$tmp\sub\big.bin",(New-Object byte[] 5000000)); 'x' | Set-Content "$tmp\sub\deep\c.txt"; 'keep me' | Set-Content "$tmp\keep\k.txt"
    cmd /c mklink /J "$tmp\sub\link" "$tmp\keep" | Out-Null
    $res=Invoke-YumShred -Paths @("$tmp\sub","$tmp\ok.txt",'C:\')
    Assert-That ($res.Shredded -ge 3 -and -not (Test-Path "$tmp\sub") -and -not (Test-Path "$tmp\ok.txt")) ('Folder shredded: {0}' -f $res.Message)
    Assert-That ((Test-Path "$tmp\keep\k.txt") -and (Get-Content "$tmp\keep\k.txt") -eq 'keep me') 'A junction is removed, never followed.'
    Assert-That (@($res.Refused).Count -eq 1 -and $res.Message -match 'whole drive') 'The drive was refused and the result says so.'
    Assert-That ($res.Bytes -ge 5000000 -and $res.Message -match 'cannot be recovered') ('Result: {0}' -f $res.Message)
    # 4b. The picked folder itself is a junction (a game moved to another drive): only the link goes.
    cmd /c mklink /J "$tmp\toplink" "$tmp\keep" | Out-Null
    $res2=Invoke-YumShred -Paths @("$tmp\toplink")
    Assert-That (-not (Test-Path "$tmp\toplink")) ('The picked link is removed: {0}' -f $res2.Message)
    Assert-That ((Test-Path "$tmp\keep\k.txt") -and (Get-Content "$tmp\keep\k.txt") -eq 'keep me') 'A picked junction is never followed: its target stays.'
    $k=Get-YumShredDriveKind -Path $tmp; Assert-That ($k -in 'SSD','HDD','') ('Drive kind: {0}' -f $k)
    if($k -eq 'SSD'){ Assert-That ($res.Ssd -and $res.Message -match 'SSD') 'SSD limits are explained.' }

    # 5. Wiring.
    $page=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\DiskCleanupPage.ps1')); $xaml=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\DiskCleanup.xaml'))
    Assert-That ($xaml -match 'x:Name="Shred"' -and $xaml -match 'x:Name="ShredMenu"' -and $page -match "'Shred'," -and $page -match "'ShredMenu',") 'Shred button and right-click switch are on the Disk Cleanup page.'
    Assert-That ($page -match 'can NEVER be recovered' -and $page -match 'MessageBoxResult\]::Cancel\)') 'YUMRAM always asks first, with Cancel as the default.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumShredRequests') 'Right-click requests are picked up by the window timer.'
    $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($cs -match '"--shred"\) return ScanRequest\(args, exeDir, "shred-request.txt"\)') 'The launcher hands right-click shreds over.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'App\Bootstrap.ps1')) -match 'Core\\Shredder\.ps1') 'Shredder module loads.'
    $menu=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Shredder.ps1'))
    Assert-That ($menu -match "Software\\Classes\\\*\\shell\\YUMRAMShred" -and $menu -match '--shred "%1"') 'Right-click entry is per user and passes the path.'
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('ShredderTest passed. Drive: {0}.' -f $(if($k){$k}else{'unknown'}))
