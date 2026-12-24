#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Builds a GitHub release package in dist\:
  YUMRAM-<version>.zip   program files + YUMRAM.exe (no user data, no tests, no screenshots)
  SHA256SUMS.txt         "<sha256>  YUMRAM-<version>.zip" - YUMRAM refuses to install an update without it
Upload both to a GitHub Release whose tag is v<version>. GitHub also publishes its own SHA-256 "digest"
for every asset; YUMRAM's updater prefers that and falls back to SHA256SUMS.txt.

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Build-Release.ps1
  -Version 9.9.9 -OutDir <dir>   (tests: build a package with another version number)
  -PreRelease r11               5.29.0: a test build, version <VERSION>-r11 (shown in About). The updater ranks it
                                below the release of the same number, so the published release replaces it.

Code signing (GitHub #9, .github/workflows/release.yml) signs in two rounds, because YUMRAM.exe is inside the zip and
the zip is inside the installer:
  -ExeOnly                 build only YUMRAM.exe into -OutDir (to be signed)
  -SignedExe <file>        build the zip and the installer around this (signed) YUMRAM.exe instead of building one
  -SumsOnly                write SHA256SUMS.txt again for the zip and installer in -OutDir (after the installer is signed)
#>
param([string]$Version,[string]$OutDir,[switch]$AsInvoker,[switch]$ExeOnly,[string]$SignedExe,[switch]$SumsOnly,[string]$PreRelease)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(-not $Version){$Version=([IO.File]::ReadAllText((Join-Path $root 'VERSION'))).Trim()}
if($PreRelease){   # 5.29.0 (CEO): test builds never carry the release's own version
    if($PreRelease -notmatch '^r\d{1,4}$'){ throw ('-PreRelease must look like r11, not "{0}".' -f $PreRelease) }
    if($Version -match '-'){ throw ('{0} is already a pre-release version.' -f $Version) }
    $Version=$Version+'-'+$PreRelease
}
if($Version -notmatch '^\d+\.\d+\.\d+(-r\d{1,4})?$'){ throw ('The version must look like 5.29.0 or 5.29.0-r1, not "{0}".' -f $Version) }
if(-not $OutDir){$OutDir=Join-Path $root 'dist'}
function Write-YumReleaseSums([string]$Dir,[string]$Ver){
    $z=Join-Path $Dir ('YUMRAM-{0}.zip' -f $Ver); $s=Join-Path $Dir ('YUMRAM-Setup-{0}.exe' -f $Ver)
    foreach($f in $z,$s){ if(-not (Test-Path -LiteralPath $f)){ throw ('Missing {0}' -f $f) } }
    $zh=(Get-FileHash -LiteralPath $z -Algorithm SHA256).Hash.ToLowerInvariant(); $sh=(Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText((Join-Path $Dir 'SHA256SUMS.txt'),(('{0}  {1}' -f $zh,[IO.Path]::GetFileName($z))+"`n"+('{0}  {1}' -f $sh,[IO.Path]::GetFileName($s))+"`n"))
    return $zh
}
if($SumsOnly){ New-Item -ItemType Directory -Path $OutDir -Force | Out-Null; $h=Write-YumReleaseSums -Dir $OutDir -Ver $Version; Write-Host ('SHA256SUMS.txt written (zip {0}).' -f $h); return }
if($ExeOnly){
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
    $buildArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'Build-Launcher.ps1'),'-Out',(Join-Path $OutDir 'YUMRAM.exe')); if($AsInvoker){$buildArgs+='-AsInvoker'}
    & powershell.exe @buildArgs
    if($LASTEXITCODE -ne 0){throw 'Building YUMRAM.exe failed.'}
    Write-Host ('YUMRAM.exe for signing: {0}' -f (Join-Path $OutDir 'YUMRAM.exe')); return
}
if($SignedExe -and -not (Test-Path -LiteralPath $SignedExe)){ throw ('Missing {0}' -f $SignedExe) }
$stage=Join-Path $env:TEMP ('yumram-release-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage -Force | Out-Null
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
try{
    # Program files only. User data (config.json, statistics, learned data, logs) is never packaged.
    # 5.12: only what runs YUMRAM. Build scripts, launcher sources, tests and docs stay in the repository.
    $include=@('App','Config','Core','UI')
    foreach($d in $include){ Copy-Item -LiteralPath (Join-Path $root $d) -Destination (Join-Path $stage $d) -Recurse -Force }
    New-Item -ItemType Directory -Path (Join-Path $stage 'Launcher') -Force | Out-Null; Copy-Item -LiteralPath (Join-Path $root 'Launcher\SafeZip.cs') -Destination (Join-Path $stage 'Launcher')   # 5.28.4 (#17): the in-app updater unpacks with it
    Copy-Item -LiteralPath (Join-Path $root 'Launcher\program-files.txt') -Destination (Join-Path $stage 'Launcher')   # 5.29.3: what uninstalling may delete
    # 5.15: the game benchmark (Settings > CPU > Measure games on this PC) ships with the program.
    New-Item -ItemType Directory -Path (Join-Path $stage 'Tools') -Force | Out-Null; Copy-Item -LiteralPath (Join-Path $root 'Tools\Bench-CpuCare.ps1') -Destination (Join-Path $stage 'Tools')
    foreach($f in 'README.md','CHANGELOG.md','LICENSE'){   # GPL: the licence text ships with every copy
    $src=Join-Path $root $f; if(Test-Path -LiteralPath $src){Copy-Item -LiteralPath $src -Destination $stage} }
    [IO.File]::WriteAllText((Join-Path $stage 'VERSION'),$Version+"`r`n")
    $cfg=Join-Path $stage 'Config\default-config.json'
    $json=[IO.File]::ReadAllText($cfg)
    $json=[regex]::Replace($json,'"Version":\s*"[^"]*"',('"Version": "{0}"' -f $Version))
    $json=[regex]::Replace($json,'"ResearchEngineVersion":\s*"[^"]*"',('"ResearchEngineVersion": "{0}"' -f ($Version -replace '-r\d+$','')))
    [IO.File]::WriteAllText($cfg,$json,(New-Object Text.UTF8Encoding($false)))
    $build=Join-Path $PSScriptRoot 'Build-Launcher.ps1'
    $buildArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',$build,'-Out',(Join-Path $stage 'YUMRAM.exe'));if($AsInvoker){$buildArgs+='-AsInvoker'}
    if($SignedExe){ Copy-Item -LiteralPath $SignedExe -Destination (Join-Path $stage 'YUMRAM.exe') -Force }
    else{
        & powershell.exe @buildArgs
        if($LASTEXITCODE -ne 0){throw 'Building YUMRAM.exe failed.'}
    }
    # 5.29.3: only now, because building YUMRAM.exe draws the icon anew. Before, the first package from a fresh copy of the code had the
    # older drawing in it and the next one the new.
    Copy-Item -LiteralPath (Join-Path $root 'Launcher\YUMRAM.ico') -Destination (Join-Path $stage 'Launcher')
    $zip=Join-Path $OutDir ('YUMRAM-{0}.zip' -f $Version)
    if(Test-Path -LiteralPath $zip){Remove-Item -LiteralPath $zip -Force}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    # 5.12.1: entry names with "/" (the ZIP standard). ZipFile.CreateFromDirectory in Windows PowerShell
    # writes "App\YUMRAM.ps1", which 7-Zip warns about and macOS/Linux unpack as flat file names.
    Add-Type -AssemblyName System.IO.Compression
    $fs=[IO.File]::Open($zip,[IO.FileMode]::CreateNew)
    try{
        $za=New-Object IO.Compression.ZipArchive($fs,[IO.Compression.ZipArchiveMode]::Create)
        try{
            # Normalize the stage and every child with the same .NET path API. Resolve-Path can return
            # provider aliases that differ between the input path and enumerated children on Windows runners.
            $stageRoot=[IO.Path]::GetFullPath($stage).TrimEnd([char[]]@('\','/'))
            $stagePrefix=$stageRoot+[IO.Path]::DirectorySeparatorChar
            # 5.29.0 (CEO): reproducible - one fixed time for every entry (the commit's own time, in UTC) and one order
            # that does not depend on the PC's language, so two builds of one commit give the same zip.
            $entryTime=$null
            try{ $ct=[string](& git -C $root log -1 --format=%cI 2>$null); if($LASTEXITCODE -eq 0 -and $ct.Trim()){ $entryTime=[DateTimeOffset]::Parse($ct.Trim(),[Globalization.CultureInfo]::InvariantCulture).ToUniversalTime() } }catch{}
            if($null -eq $entryTime){ $entryTime=New-Object DateTimeOffset 2026,1,1,0,0,0,([TimeSpan]::Zero); Write-Host 'No git commit here: the zip entries get the time 2026-01-01.' }
            $byName=New-Object 'System.Collections.Generic.SortedDictionary[string,object]' ([StringComparer]::Ordinal)
            foreach($sf in (Get-ChildItem -LiteralPath $stage -Recurse -File)){ $byName[[IO.Path]::GetFullPath([string]$sf.FullName)]=$sf }
            foreach($file in $byName.Values){
                $filePath=[IO.Path]::GetFullPath([string]$file.FullName)
                if(-not $filePath.StartsWith($stagePrefix,[StringComparison]::OrdinalIgnoreCase)){ throw ("Release file is outside the staging directory: {0}" -f $filePath) }
                $name=$filePath.Substring($stagePrefix.Length).Replace('\','/')
                if([string]::IsNullOrWhiteSpace($name)){ throw ("Invalid empty ZIP entry for {0}" -f $filePath) }
                $entry=$za.CreateEntry($name,[IO.Compression.CompressionLevel]::Optimal)
                $entry.LastWriteTime=$entryTime
                $es=$entry.Open();$in=[IO.File]::OpenRead($file.FullName)
                try{$in.CopyTo($es)}finally{$in.Dispose();$es.Dispose()}
            }
        }finally{$za.Dispose()}
    }finally{$fs.Dispose()}
    # 5.12: YUMRAM-Setup-<version>.exe - per-user installer with the zip embedded (Launcher\YumramSetup.cs).
    $setupExe=Join-Path $OutDir ('YUMRAM-Setup-{0}.exe' -f $Version)
    $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $refs=@('System.Windows.Forms.dll','System.Drawing.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll','Microsoft.CSharp.dll','System.Core.dll') | ForEach-Object { '/reference:'+$_ }
    $setupArgs=@('/nologo','/target:winexe','/optimize+',('/out:"{0}"' -f $setupExe),('/win32icon:"{0}"' -f (Join-Path $root 'Launcher\YUMRAM.ico')),('/resource:"{0}",YUMRAM.zip' -f $zip))+$refs+@(('"{0}"' -f (Join-Path $root 'Launcher\YumramSetup.cs')),('"{0}"' -f (Join-Path $root 'Launcher\SafeZip.cs')),('"{0}"' -f ($setupVer=& (Join-Path $PSScriptRoot 'New-VersionInfo.ps1') -Version $Version)))
    $setupOut=& $csc @setupArgs 2>&1
    try{ Remove-Item -LiteralPath $setupVer -Force -ErrorAction SilentlyContinue }catch{}
    if($LASTEXITCODE -ne 0){throw ("Building the installer failed:`n{0}" -f ($setupOut -join "`n"))}
    & (Join-Path $PSScriptRoot 'Set-ReproducibleExe.ps1') -Path $setupExe | Out-Null   # 5.29.0: same source, same bytes (before signing)
    $hash=Write-YumReleaseSums -Dir $OutDir -Ver $Version
    Write-Host ('Installer: {0} ({1:N0} KB)' -f $setupExe,((Get-Item $setupExe).Length/1KB))
    Write-Host ('Release package: {0} ({1:N0} KB)' -f $zip,((Get-Item $zip).Length/1KB))
    Write-Host ('SHA-256: {0}' -f $hash)
    Write-Host ('Next: create GitHub release tag v{0}, attach YUMRAM-Setup-{0}.exe, the zip and SHA256SUMS.txt.' -f $Version)
}finally{ Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
