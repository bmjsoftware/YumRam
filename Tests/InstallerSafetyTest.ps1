#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #17): the installer, the updater and YUMRAM.exe unpack with Launcher\SafeZip.cs - no entry can leave the
# unpack folder (also not "..\YUMRAM-backup\x", which a prefix check without a trailing separator let through), unsafe
# names and oversized packages are refused before anything is written, and an upgrade is all-or-nothing with user data kept.
# Runs on Windows PowerShell 5.1 / .NET Framework 4.x (the supported baseline).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
Add-Type -Path (Join-Path $repoRoot 'Launcher\SafeZip.cs') -ReferencedAssemblies 'System.IO.Compression'
$work=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yumzip-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $work | Out-Null
function New-TestZip([string]$Path,[hashtable[]]$Entries){
    $fs=[IO.File]::Open($Path,[IO.FileMode]::CreateNew); $z=New-Object IO.Compression.ZipArchive($fs,[IO.Compression.ZipArchiveMode]::Create)
    try{ foreach($e in $Entries){ $en=$z.CreateEntry([string]$e.N); $s=$en.Open(); try{ $b=[Text.Encoding]::UTF8.GetBytes([string]$e.C); $s.Write($b,0,$b.Length) }finally{ $s.Dispose() } } }finally{ $z.Dispose(); $fs.Dispose() }
}
try{
    # 1. Unsafe names are refused before anything is written.
    $bad=@('../YUMRAM-backup/payload.txt','..\YUMRAM-backup\payload.txt','App/../../x.txt','C:/Windows/x.txt','\\server\share\x.txt','/rooted.txt','a:b.txt','file.txt:stream','CON','aux.txt','App/com1.ps1','x.','x ',' x','App//double.txt','a*b.txt',('ctl'+[char]1+'.txt'),'App/./x.txt')
    $i=0
    foreach($n in $bad){
        $i++; $zp=Join-Path $work "bad$i.zip"
        try{ New-TestZip $zp @(@{N='VERSION';C='1'},@{N=$n;C='evil'}) }catch{
            # .NET itself will not write some of these names into a zip; the name check must refuse them too.
            $e2=$null; try{ [void][YumZip.SafeZip]::CheckEntryName($n) }catch{ $e2=$_ }; Assert-That ($null -ne $e2) ("Unsafe entry name is refused: {0}" -f $n); continue }
        $dest=Join-Path $work "out$i"; $err=$null
        try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,$dest) }catch{ $err=$_.Exception }
        Assert-That ($null -ne $err) ("Unsafe entry name is refused: {0}" -f $n)
        Assert-That (-not (Test-Path -LiteralPath $dest)) ("Nothing is written when an entry is unsafe: {0}" -f $n)
    }
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $work 'YUMRAM-backup'))) 'No file landed next to the unpack folder.'
    # Duplicates, case collisions and file/folder clashes.
    foreach($set in @(@('App/a.ps1','App/a.ps1'),@('App/A.ps1','app/a.PS1'),@('App/x','App/x/y.txt'))){
        $i++; $zp=Join-Path $work "dup$i.zip"; New-TestZip $zp @(@{N=$set[0];C='1'},@{N=$set[1];C='2'})
        $err=$null; try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,(Join-Path $work "out$i")) }catch{ $err=$_.Exception }
        Assert-That ($null -ne $err) ('Colliding entries are refused: {0}' -f ($set -join ' + '))
    }
    # The boundary check itself: a sibling with the same prefix is outside.
    Assert-That (-not [YumZip.SafeZip]::IsInside('C:\X\YUMRAM','C:\X\YUMRAM-backup\a')) 'A sibling folder sharing the name prefix is outside.'
    Assert-That ([YumZip.SafeZip]::IsInside('C:\X\YUMRAM','C:\X\YUMRAM\App\a')) 'A child is inside.'
    # Limits: too many files, too deep, extreme compression.
    $i++; $zp=Join-Path $work "many.zip"; New-TestZip $zp @(1..5001 | ForEach-Object { @{N="f$_.txt";C='x'} })
    $err=$null; try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,(Join-Path $work 'outmany')) }catch{ $err=$_.Exception }; Assert-That ($null -ne $err) 'Too many files are refused.'
    $zp=Join-Path $work "deep.zip"; New-TestZip $zp @(@{N=((1..17 | ForEach-Object { 'd' }) -join '/')+'/x.txt';C='x'})
    $err=$null; try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,(Join-Path $work 'outdeep')) }catch{ $err=$_.Exception }; Assert-That ($null -ne $err) 'Folders nested too deep are refused.'
    $zp=Join-Path $work "bomb.zip"; New-TestZip $zp @(@{N='big.txt';C=('A'*(3MB))})
    $err=$null; try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,(Join-Path $work 'outbomb')) }catch{ $err=$_.Exception }; Assert-That ($null -ne $err -and $err.Message -match 'compressed') 'An extreme compression ratio (zip bomb) is refused.'
    # An existing folder, and a folder behind a junction, are refused.
    $zp=Join-Path $work 'ok.zip'; New-TestZip $zp @(@{N='VERSION';C='9.9.9'},@{N='YUMRAM.exe';C='exe'},@{N='App/YUMRAM.ps1';C='# new'})
    $exist=Join-Path $work 'exists'; New-Item -ItemType Directory $exist | Out-Null
    $err=$null; try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,$exist) }catch{ $err=$_.Exception }; Assert-That ($null -ne $err) 'Unpacking into an existing folder is refused (always a fresh folder).'
    $real=Join-Path $work 'elsewhere'; New-Item -ItemType Directory $real | Out-Null; $jn=Join-Path $work 'junction'
    cmd /c mklink /J "$jn" "$real" | Out-Null
    $err=$null; try{ [void][YumZip.SafeZip]::ExtractToNewFolder($zp,(Join-Path $jn 'inside')) }catch{ $err=$_.Exception }
    Assert-That ($null -ne $err -and -not (Test-Path -LiteralPath (Join-Path $real 'inside'))) 'Unpacking behind a junction is refused.'
    cmd /c rmdir "$jn" | Out-Null
    # A good package unpacks.
    $n=[YumZip.SafeZip]::ExtractToNewFolder($zp,(Join-Path $work 'good'))
    Assert-That ($n -eq 3 -and [IO.File]::ReadAllText((Join-Path $work 'good\App\YUMRAM.ps1')) -eq '# new') 'A good package unpacks completely.'

    # 2. The real installer: upgrade keeps user data; a failed upgrade puts the old version back.
    $payload=Join-Path $work 'payload'; New-Item -ItemType Directory (Join-Path $payload 'App') | Out-Null; New-Item -ItemType Directory (Join-Path $payload 'Core') | Out-Null
    [IO.File]::WriteAllText((Join-Path $payload 'VERSION'),"9.9.9`r`n"); [IO.File]::WriteAllText((Join-Path $payload 'YUMRAM.exe'),'new exe')
    [IO.File]::WriteAllText((Join-Path $payload 'App\YUMRAM.ps1'),'# new'); [IO.File]::WriteAllText((Join-Path $payload 'Core\A.ps1'),'# new A'); [IO.File]::WriteAllText((Join-Path $payload 'Core\B.ps1'),'# new B')
    $pz=Join-Path $work 'payload.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($payload,$pz)
    $exe=Join-Path $work 'setup.exe'; $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $refs=@('System.Windows.Forms.dll','System.Drawing.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll','Microsoft.CSharp.dll','System.Core.dll') | ForEach-Object { '/reference:'+$_ }
    $out=& $csc /nologo /target:winexe ('/out:'+$exe) ('/resource:'+$pz+',YUMRAM.zip') @refs (Join-Path $repoRoot 'Launcher\YumramSetup.cs') (Join-Path $repoRoot 'Launcher\SafeZip.cs') 2>&1
    Assert-That ($LASTEXITCODE -eq 0) ('Setup compiles: '+(($out | Out-String).Trim()))
    $inst=Join-Path $work 'inst'
    function Install-Old { if(Test-Path $inst){ Remove-Item $inst -Recurse -Force }; New-Item -ItemType Directory (Join-Path $inst 'App'),(Join-Path $inst 'Core') | Out-Null
        [IO.File]::WriteAllText((Join-Path $inst 'VERSION'),"1.0.0`r`n"); [IO.File]::WriteAllText((Join-Path $inst 'YUMRAM.exe'),'old exe'); [IO.File]::WriteAllText((Join-Path $inst 'App\YUMRAM.ps1'),'# old')
        [IO.File]::WriteAllText((Join-Path $inst 'Core\A.ps1'),'# old A'); [IO.File]::WriteAllText((Join-Path $inst 'Core\B.ps1'),'# old B'); [IO.File]::WriteAllText((Join-Path $inst 'config.json'),'{"mine":1}'); [IO.File]::WriteAllText((Join-Path $inst 'YUMRAM.log'),'my log') }
    function Invoke-Setup { $p=Start-Process -FilePath $exe -ArgumentList @('/S','/NoLaunch','/Look=0','/NoRegister','/NoShortcuts',('"/D={0}"' -f $inst)) -Wait -PassThru -WindowStyle Hidden; return $p.ExitCode }
    Install-Old
    $code=Invoke-Setup
    Assert-That ($code -eq 0 -and [IO.File]::ReadAllText((Join-Path $inst 'Core\B.ps1')) -eq '# new B' -and [IO.File]::ReadAllText((Join-Path $inst 'config.json')) -eq '{"mine":1}' -and [IO.File]::ReadAllText((Join-Path $inst 'YUMRAM.log')) -eq 'my log') 'An upgrade installs the new files and keeps the user''s settings and log exactly.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $inst '.previous\Core\B.ps1')) -eq '# old B' -and -not (Test-Path (Join-Path $inst '.previous\config.json'))) 'The previous version is kept in .previous (program files only).'
    Assert-That (-not @(Get-ChildItem -LiteralPath $work -Directory -Filter 'inst.setup-*').Count) 'The unpack folder is removed afterwards.'
    # A locked file makes the copy fail halfway -> the old version comes back.
    Install-Old
    $lock=[IO.File]::Open((Join-Path $inst 'Core\B.ps1'),'Open','Read','None')
    try{ $code=Invoke-Setup }finally{ $lock.Dispose() }
    Assert-That ($code -ne 0) 'A failed upgrade reports failure.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $inst 'Core\A.ps1')) -eq '# old A' -and [IO.File]::ReadAllText((Join-Path $inst 'App\YUMRAM.ps1')) -eq '# old' -and [IO.File]::ReadAllText((Join-Path $inst 'VERSION')).Trim() -eq '1.0.0') 'A failed upgrade leaves the complete old version, not a mix.'
    Assert-That ([IO.File]::ReadAllText((Join-Path $inst 'config.json')) -eq '{"mine":1}') 'User data survives a failed upgrade.'

    # 3. The updater and YUMRAM.exe use the checked extraction.
    $up=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Updates.ps1')); $ln=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($up -match 'YumZip\.SafeZip\]::ExtractToNewFolder') 'The in-app updater unpacks with SafeZip.'
    Assert-That ($ln -match 'HasReparsePoint\(staging' -and $ln -match '\.previous-new') 'YUMRAM.exe checks the staged update for links and builds the new backup before replacing the old one.'
    $br=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Release.ps1')); $bl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-Launcher.ps1'))
    Assert-That ($br -match 'SafeZip\.cs' -and $bl -match 'SafeZip\.cs') 'The installer, the launcher and the release package include SafeZip.cs.'
    Write-Host 'InstallerSafetyTest passed.'
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
