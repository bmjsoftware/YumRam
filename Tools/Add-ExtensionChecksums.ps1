#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.29.3 (Q-108): run before the daily lists are published. Adds the SHA-256 of the browser extension list and of its reasons
  to yumram-threat-db.sha256, one line each under the line of the zip. When GitHub's API turns YUMRAM down (60 questions an
  hour per internet connection), YUMRAM reads that file instead and can then check these two lists as well.
  A list that was not built today stays published as it is: its line comes from -Published, the release as the API gives it.
  5.28.3 to 5.29.2 look only for the line of the zip, wherever it is in the file.
#>
param([Parameter(Mandatory=$true)][string]$Dir,$Published=$null)
$ErrorActionPreference='Stop'
$sum=Join-Path $Dir 'yumram-threat-db.sha256'
$lines=@([IO.File]::ReadAllLines($sum) | Where-Object { $_ -match '^[0-9a-f]{64}  yumram-threat-db\.zip$' })
if($lines.Count -ne 1){ throw 'The checksum file has no line for the zip.' }
foreach($n in 'yumram-extensions.txt','yumram-extension-reasons.txt'){
    $f=Join-Path $Dir $n; $sha=''
    if([IO.File]::Exists($f)){ $sha=(Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() }
    elseif($null -ne $Published){ $a=@($Published.assets | Where-Object { [string]$_.name -eq $n } | Select-Object -First 1); if($a.Count -and [string]$a[0].digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToLowerInvariant() } }
    if($sha){ $lines+=('{0}  {1}' -f $sha,$n) }else{ Write-Host ('::warning::No checksum for {0}.' -f $n) }
}
[IO.File]::WriteAllText($sum,(($lines -join "`n")+"`n"))
$lines
