#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Builds Core\YumTunnel.exe (YUMRAM's own VPN tunnel service) from Core\VpnTunnel.cs with the C# compiler that ships
with .NET Framework 4, and records which source it was built from in Core\YumTunnel.source-sha256.txt.

5.28.4 (GitHub #14): the engine used to be compiled on the user's PC, as administrator, from the program folder. It is
now built here, once, shipped with the release, and only copied and hash-checked by the administrator helper
(Core\Admin\VpnAdmin.ps1). Run this after every change to Core\VpnTunnel.cs; Tests\VpnAdminSafetyTest.ps1 fails when
the recorded source does not match.

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Build-VpnEngine.ps1
#>
param([string]$Out)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if(-not $Out){ $Out=Join-Path $root 'Core\YumTunnel.exe' }
$src=Join-Path $root 'Core\VpnTunnel.cs'
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if(-not (Test-Path -LiteralPath $csc)){ $csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if(-not (Test-Path -LiteralPath $csc)){ throw 'The .NET Framework 4 C# compiler (csc.exe) was not found.' }
$tmp=$Out+'.building'
& $csc /nologo /target:exe /platform:anycpu /optimize+ /reference:System.ServiceProcess.dll ('/out:'+$tmp) $src
if($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tmp)){ throw 'Building YumTunnel.exe failed.' }
Move-Item -LiteralPath $tmp -Destination $Out -Force
# The source hash ignores line endings (git may check the file out with LF or CRLF).
$text=[IO.File]::ReadAllText($src) -replace "`r`n","`n"
$sha=[Security.Cryptography.SHA256]::Create()
$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','')
[IO.File]::WriteAllText((Join-Path $root 'Core\YumTunnel.source-sha256.txt'),$hash+"`r`n",(New-Object Text.UTF8Encoding $false))
Write-Host ('Built {0} ({1} bytes) from VpnTunnel.cs {2}' -f $Out,(Get-Item -LiteralPath $Out).Length,$hash)
