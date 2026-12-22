#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.0 (TODO, CEO 2026-12-14): the real-time file guard watches %TEMP% and scanned every file YUMRAM unpacked there while
# it updated itself. It now skips a file only when it is in the work folder THIS YUMRAM made for THIS update and still has
# the SHA-256 read from the signed download. The real Install-YumUpdate runs (-NoLaunch: nothing is started) on a small
# package built here; only the download and the signature check are stood in for. TEMP points into a throw-away folder.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$base=[IO.Path]::Combine($env:LOCALAPPDATA,'Temp')   # long form (GitHub's TEMP is the 8.3 short form)
$tmp=Join-Path $base ('yum-fgupd-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$savedTemp=$env:TEMP; $savedTmp=$env:TMP
try{
$cfg=Join-Path $tmp 'config'; New-Item -ItemType Directory $cfg | Out-Null
$env:TEMP=Join-Path $tmp 'temp'; $env:TMP=$env:TEMP; New-Item -ItemType Directory $env:TEMP | Out-Null
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
$script:RealRuntime=${function:New-YumRamRuntime}; function New-YumRamRuntime { $r=& $script:RealRuntime; $r.ConfigDirectory=$cfg; return $r }
Initialize-YumConfig; $script:Yum.Config.Logging=$false
Assert-That ([string]$script:Yum.ConfigDirectory -eq $cfg) 'The test writes only to its own settings folder.'

# ---------- a small "9.9.8" package and the update YUMRAM would install
$src=Join-Path $tmp 'pkg-src'
$files=@{'App\YUMRAM.ps1'='# the app';'Core\A.ps1'='# a';'VERSION'='9.9.8';'Tools\Run.cmd'='@echo off'}
foreach($k in $files.Keys){ $p=Join-Path $src $k; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $p)); [IO.File]::WriteAllText($p,$files[$k]) }
$exeBytes=New-Object byte[] 4096; (New-Object Random 7).NextBytes($exeBytes); $exeBytes[0]=0x4D; $exeBytes[1]=0x5A
[IO.File]::WriteAllBytes((Join-Path $src 'YUMRAM.exe'),$exeBytes)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$pkg=Join-Path $tmp 'YUMRAM-9.9.8.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($src,$pkg)
$pkgSha=(Get-FileHash -LiteralPath $pkg -Algorithm SHA256).Hash
function Confirm-YumUpdateManifest { param($Version,$ZipName) return $script:SignedSha }   # stands in for the signed manifest
function Invoke-YumUpdateRequest { param($Url,$OutFile) Copy-Item -LiteralPath $script:Pkg -Destination $OutFile }   # stands in for the download
$script:Pkg=$pkg; $script:SignedSha=$pkgSha
$info=[pscustomobject]@{Latest='9.9.8';ZipName='YUMRAM-9.9.8.zip';ZipUrl='https://example.invalid/YUMRAM-9.9.8.zip';Sha256=$pkgSha}

Assert-That ($null -eq $script:Yum['UpdateWork']) 'Nothing is skipped before an update.'
$r=Install-YumUpdate -Info $info -NoLaunch
Assert-That ([bool]$r.Success) ('The update is staged ({0}).' -f $r.Message)
$w=$script:Yum['UpdateWork']
Assert-That ($null -ne $w) 'The update this YUMRAM unpacks is known to the file guard.'
$work=[string]$w.Folder
Assert-That ($work -like (Join-Path $cfg 'Runtime\Updates\YUMRAM-update-9.9.8-*') -and (Test-YumUpdateWorkPath -Path (Join-Path $work 'x'))) ('It is the work folder Install-YumUpdate made ({0}).' -f $work)
$staging=Join-Path $work 'staging'
$own="YUMRAM's own checked update"

# ---------- skipped: exactly the unpacked package files and the checked download, unchanged
foreach($rel in 'App\YUMRAM.ps1','Core\A.ps1','Tools\Run.cmd','YUMRAM.exe'){
    Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $staging $rel)) -ceq $own) ('{0} of the update is not scanned again.' -f $rel)
}
Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $work 'YUMRAM-9.9.8.zip')) -ceq $own) 'The checked download is not scanned again.'

# ---------- scanned as before
# A copy of the folder name elsewhere (another random part, another folder in Temp, the Downloads folder).
$fake12=Join-Path $env:TEMP 'YUMRAM-update-9.9.8-0123456789ab'
$nested=Join-Path $env:TEMP ('other\'+[IO.Path]::GetFileName($work))
$dl=Join-Path $tmp ('Downloads\'+[IO.Path]::GetFileName($work))
foreach($copy in $fake12,$nested,$dl){
    Copy-Item -LiteralPath $work -Destination $copy -Recurse
    foreach($rel in 'staging\App\YUMRAM.ps1','staging\YUMRAM.exe','YUMRAM-9.9.8.zip'){
        Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $copy $rel)) -eq '') ('A copy with the same files under another folder is scanned ({0}).' -f (Join-Path $copy $rel))
    }
}
# A file changed inside the real folder, and a file the package does not have.
Add-Content -LiteralPath (Join-Path $staging 'Core\A.ps1') -Value 'Write-Host planted'
Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $staging 'Core\A.ps1')) -eq '') 'A file changed inside the real update folder is scanned.'
[IO.File]::WriteAllText((Join-Path $staging 'Core\Planted.ps1'),'Write-Host planted')
Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $staging 'Core\Planted.ps1')) -eq '') 'A file added to the real update folder is scanned.'
[IO.File]::WriteAllText((Join-Path $staging 'Core\A.ps1'),'# a')   # the same bytes again: the package file once more
Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $staging 'Core\A.ps1')) -ceq $own) 'Put back exactly, it is the package file again.'
# After an hour the record no longer counts.
$w.At=[datetime]::UtcNow.AddMinutes(-61)
Assert-That ((Test-YumFileGuardCandidate -Path (Join-Path $staging 'App\YUMRAM.ps1')) -eq '') 'An hour later the update folder is scanned like any other.'
$w.At=[datetime]::UtcNow

# ---------- the process Guard (QA's 3/3): YUMRAM's own updater only in its own folder
$exeOwn=Join-Path $staging 'YUMRAM.exe'
Assert-That ($null -eq (Test-YumGuardFile -Path $exeOwn)) 'The checked updater in its own update folder is not flagged.'
$elsewhere=Join-Path $env:TEMP 'other-place\YUMRAM.exe'; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $elsewhere)); Copy-Item -LiteralPath $exeOwn -Destination $elsewhere
$v=Test-YumGuardFile -Path $elsewhere
Assert-That ($null -ne $v -and $v.Why -match 'temporary folder') 'The same YUMRAM.exe copied to another Temp folder is still flagged.'

# ---------- 5.29.3: the update is unpacked in YUMRAM's own folder; Temp only when nothing can be made there
Assert-That (@(Get-ChildItem -LiteralPath $env:TEMP -Directory | Where-Object { $_.FullName -ne $fake12 -and $_.Name -like 'YUMRAM-update-*' }).Count -eq 0) 'The update left nothing in Temp.'
$noDir=Join-Path $tmp 'cfg2'; New-Item -ItemType Directory $noDir | Out-Null; [IO.File]::WriteAllText((Join-Path $noDir 'Runtime'),'a file, so no folder can be made here')
try{ $script:Yum.ConfigDirectory=$noDir; $rt=Install-YumUpdate -Info $info -NoLaunch }finally{ $script:Yum.ConfigDirectory=$cfg }
Assert-That ([bool]$rt.Success -and [string]$rt.Staging -like (Join-Path $env:TEMP 'YUMRAM-update-9.9.8-*')) ('Without a usable folder of its own the update still works, from Temp ({0}).' -f $rt.Message)

# ---------- an update that fails after the check leaves nothing skipped
$script:Yum['UpdateWork']=$null
$info2=[pscustomobject]@{Latest='9.9.7';ZipName='YUMRAM-9.9.8.zip';ZipUrl='https://example.invalid/YUMRAM-9.9.8.zip';Sha256=$pkgSha}   # the package says 9.9.8
$r2=Install-YumUpdate -Info $info2 -NoLaunch
Assert-That (-not $r2.Success) 'An update whose package is another version fails.'
Assert-That ($null -eq $script:Yum['UpdateWork']) 'A failed update leaves no folder the file guard skips.'
# A download that does not match the signed list is never recorded at all.
$script:SignedSha=('0'*64)
$r3=Install-YumUpdate -Info $info -NoLaunch
Assert-That (-not $r3.Success -and $null -eq $script:Yum['UpdateWork']) 'A download the signature does not vouch for is not skipped.'

# ---------- the record itself: Register-YumUpdateWork / Test-YumOwnUpdateFile / Unregister-YumUpdateWork
Register-YumUpdateWork -Folder $work -Zip (Join-Path $work 'YUMRAM-9.9.8.zip') -ZipSha256 $pkgSha
Assert-That (Test-YumOwnUpdateFile -Path (Join-Path $staging 'App\YUMRAM.ps1')) 'Registered again, the unchanged package file counts.'
Assert-That (-not (Test-YumOwnUpdateFile -Path (Join-Path $staging 'Core\Planted.ps1'))) 'A file the package does not have never counts.'
Unregister-YumUpdateWork
Assert-That (-not (Test-YumOwnUpdateFile -Path (Join-Path $staging 'App\YUMRAM.ps1'))) 'Unregistered, nothing counts.'

# ---------- wiring: the file guard's tick asks Test-YumFileGuardCandidate, and the worker loads Updates.ps1
$guard=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Guard.ps1'))
Assert-That ($guard -match 'TakeSettled\(2000\)\)\)\{ if\(-not \(Test-YumFileGuardCandidate') 'The tick skips only what Test-YumFileGuardCandidate rules out.'
Assert-That (@(Get-YumControllerWorkerModules) -contains 'Core\Updates.ps1') 'The guard''s worker has Test-YumOwnUpdateFile.'
"FileGuardOwnUpdateTest passed: only this YUMRAM's own unchanged update files are skipped; copies, changed and added files are scanned."
}finally{
    $env:TEMP=$savedTemp; $env:TMP=$savedTmp
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
