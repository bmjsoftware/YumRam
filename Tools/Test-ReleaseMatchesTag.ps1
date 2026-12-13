#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
5.28.8 (QA safety item): before Tools\Sign-UpdateManifest.ps1 signs a release, the files GitHub serves are compared with
a build made here from the release's git tag, so a release swapped on GitHub is never signed:
  - the zip holds exactly the same files, and every file except YUMRAM.exe is byte-for-byte the same;
  - YUMRAM.exe and the installer have the same code fingerprint (Tools\Get-ReleaseCodeFingerprint.ps1: types, methods,
    IL, resources) - the compiler never builds the same bytes twice, and code signing changes them too;
  - the zip inside the installer is exactly the published zip.
Throws a plain reason on the first difference. -LocalDir is a folder with an existing local build (tests); without it the
tag v<Version> is checked out into a temporary worktree (never this checkout: its branch and uncommitted work are not
touched) and built there with Tools\Build-Release.ps1; the copy is removed afterwards, also when the check fails.
#>
param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Setup,[Parameter(Mandatory=$true)][string]$Version,[string]$LocalDir)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$root=Split-Path -Parent $PSScriptRoot
$fpScript=Join-Path $PSScriptRoot 'Get-ReleaseCodeFingerprint.ps1'
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
function Get-ReleaseFingerprint([string]$Exe,[string]$Save,[string]$To){
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',$fpScript,'-Path',$Exe); if($Save){ $a+=@('-SaveResource',$Save,'-To',$To) }
    $out=@(& $ps @a 2>&1); if($LASTEXITCODE -ne 0){ throw ('Could not read the code of {0}: {1}' -f $Exe,($out -join ' ')) }
    return ([string]$out[-1]).Trim()
}
function Read-ReleaseZip([string]$Path){
    $d=@{}; $za=[IO.Compression.ZipFile]::OpenRead($Path)
    try{ foreach($e in $za.Entries){ if($e.FullName.EndsWith('/')){ continue }; $s=$e.Open(); $ms=New-Object IO.MemoryStream; try{ $s.CopyTo($ms) }finally{ $s.Dispose() }; $d[$e.FullName]=$ms.ToArray() } }
    finally{ $za.Dispose() }
    return $d
}
$tmp=Join-Path $env:TEMP ('yumram-match-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$wt=$null
try{
    if(-not $LocalDir){
        & git -C $root rev-parse -q --verify ('refs/tags/v{0}' -f $Version) | Out-Null
        if($LASTEXITCODE -ne 0){ throw ('There is no tag v{0} here - run "git fetch --tags" first. Not signed.' -f $Version) }
        $wt=Join-Path $tmp 'src'
        & git -C $root worktree add -q --detach $wt ('v{0}' -f $Version) 2>&1 | Out-Null
        if($LASTEXITCODE -ne 0){ throw ('Could not check out v{0} to build it here. Not signed.' -f $Version) }
        $LocalDir=Join-Path $tmp 'build'
        & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $wt 'Tools\Build-Release.ps1') -Version $Version -OutDir $LocalDir | Out-Null
        if($LASTEXITCODE -ne 0){ throw ('Building v{0} here failed. Not signed.' -f $Version) }
    }
    $lz=Join-Path $LocalDir ('YUMRAM-{0}.zip' -f $Version); $ls=Join-Path $LocalDir ('YUMRAM-Setup-{0}.exe' -f $Version)
    foreach($f in $lz,$ls){ if(-not (Test-Path -LiteralPath $f)){ throw ('The local build has no {0}.' -f $f) } }

    $pub=Read-ReleaseZip $Zip; $loc=Read-ReleaseZip $lz
    $extra=@($pub.Keys | Where-Object { -not $loc.ContainsKey($_) } | Sort-Object); $missing=@($loc.Keys | Where-Object { -not $pub.ContainsKey($_) } | Sort-Object)
    if($extra.Count){ throw ('The published zip has files the tag does not build: {0}. Not signed.' -f ($extra -join ', ')) }
    if($missing.Count){ throw ('The published zip lacks files the tag builds: {0}. Not signed.' -f ($missing -join ', ')) }
    foreach($n in @($pub.Keys | Sort-Object)){
        if($n -eq 'YUMRAM.exe'){ continue }
        $a=$pub[$n]; $b=$loc[$n]
        if($a.Length -ne $b.Length -or -not [Linq.Enumerable]::SequenceEqual([byte[]]$a,[byte[]]$b)){ throw ('{0} in the published zip differs from the tag''s. Not signed.' -f $n) }
    }
    $pe=Join-Path $tmp 'pub-YUMRAM.exe'; $le=Join-Path $tmp 'loc-YUMRAM.exe'
    [IO.File]::WriteAllBytes($pe,$pub['YUMRAM.exe']); [IO.File]::WriteAllBytes($le,$loc['YUMRAM.exe'])
    if((Get-ReleaseFingerprint $pe) -ne (Get-ReleaseFingerprint $le)){ throw 'YUMRAM.exe in the published zip is not the code the tag builds. Not signed.' }
    $inner=Join-Path $tmp 'setup-inner.zip'
    if((Get-ReleaseFingerprint $Setup 'YUMRAM.zip' $inner) -ne (Get-ReleaseFingerprint $ls 'YUMRAM.zip' (Join-Path $tmp 'loc-inner.zip'))){ throw 'The published installer is not the code the tag builds. Not signed.' }
    if(-not (Test-Path -LiteralPath $inner) -or (Get-FileHash -LiteralPath $inner -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash){ throw 'The zip inside the published installer is not the published zip. Not signed.' }
    ('Matches the tag: {0} files in the zip, YUMRAM.exe and the installer have the same code, the installer carries the published zip.' -f $pub.Count)
}finally{
    if($wt){ & git -C $root worktree remove --force $wt 2>&1 | Out-Null }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    if($wt){ & git -C $root worktree prune 2>&1 | Out-Null }   # even if the removal failed, git forgets the temporary copy
}
