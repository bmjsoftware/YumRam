#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
.SYNOPSIS
  Are these exactly the release files that were built? (5.29.3, .github/workflows/release.yml)
.DESCRIPTION
  The release workflow builds in one job, scans with Microsoft Defender in others and saves the draft in the last one.
  This makes sure every job has the same files: SHA256SUMS.txt must have the hash the build job gave (-SumsHash), and the
  zip and the installer must match SHA256SUMS.txt. Anything missing, different or extra is an error.
.EXAMPLE
  Tools\Confirm-ReleaseFiles.ps1 -Dir dist -Version 5.29.3 -SumsHash <SHA-256 of SHA256SUMS.txt>
#>
param([Parameter(Mandatory=$true)][string]$Dir,[Parameter(Mandatory=$true)][string]$Version,[Parameter(Mandatory=$true)][string]$SumsHash)
$ErrorActionPreference='Stop'
$sums=Join-Path $Dir 'SHA256SUMS.txt'
$names=@("YUMRAM-$Version.zip","YUMRAM-Setup-$Version.exe")
foreach($n in @($names)+'SHA256SUMS.txt'){ if(-not (Test-Path -LiteralPath (Join-Path $Dir $n))){ throw "Missing $n" } }
$extra=@(Get-ChildItem -LiteralPath $Dir -Force | Where-Object { (@($names)+'SHA256SUMS.txt') -notcontains $_.Name })
if($extra.Count){ throw ('Not a release file: {0}' -f (($extra | ForEach-Object { $_.Name }) -join ', ')) }
if($SumsHash -notmatch '^[0-9a-fA-F]{64}$'){ throw 'The build job gave no hash of SHA256SUMS.txt.' }
$h=(Get-FileHash -LiteralPath $sums -Algorithm SHA256).Hash
if($h -ne $SumsHash){ throw "SHA256SUMS.txt is not the one that was built ($h)." }
$lines=@([IO.File]::ReadAllLines((Resolve-Path -LiteralPath $sums).Path) | Where-Object { $_.Trim() })
foreach($n in $names){
    $h=(Get-FileHash -LiteralPath (Join-Path $Dir $n) -Algorithm SHA256).Hash.ToLowerInvariant()
    if(@($lines | Where-Object { $_ -match ('^'+$h+'\s+\*?'+[regex]::Escape($n)+'$') }).Count -ne 1){ throw "$n does not match SHA256SUMS.txt ($h)." }
    "$h  $n"
}
