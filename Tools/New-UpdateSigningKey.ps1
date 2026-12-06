#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Creates BMJ Software's YUMRAM update-signing keys (ECDSA P-256), once. Issue #9: the signature that YUMRAM's updater
checks must not depend on GitHub, so the private keys never go to GitHub.

  primary  %APPDATA%\BMJ Software\YUMRAM update signing\primary.key - encrypted for this Windows user (DPAPI);
           Tools\Sign-UpdateManifest.ps1 signs every release with it.
  backup   written to -BackupFile as plain base64. Move it OFFLINE (USB stick, password manager) and delete it here.
           It signs only if the primary key is lost; YUMRAM trusts both.

Prints the two public keys to paste into Core\Updates.ps1 ($script:YumUpdateSigningKeys).
Refuses to overwrite an existing primary key: replacing it would make every installed YUMRAM refuse updates.

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\New-UpdateSigningKey.ps1 -BackupFile <path>
#>
param([Parameter(Mandatory=$true)][string]$BackupFile)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Security
$dir=Join-Path $env:APPDATA 'BMJ Software\YUMRAM update signing'
$primaryFile=Join-Path $dir 'primary.key'
if(Test-Path -LiteralPath $primaryFile){ throw "A primary key already exists ($primaryFile). It is never replaced." }
if(Test-Path -LiteralPath $BackupFile){ throw "$BackupFile already exists." }
New-Item -ItemType Directory -Path $dir -Force | Out-Null

function New-YumEcKey {
    $p=New-Object Security.Cryptography.CngKeyCreationParameters
    $p.ExportPolicy=[Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $k=[Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,[NullString]::Value,$p)
    try{ return [pscustomobject]@{
        Private=$k.Export([Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob)
        Public=[Convert]::ToBase64String($k.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)) } }
    finally{ $k.Dispose() }
}
$primary=New-YumEcKey; $backup=New-YumEcKey
# The backup first: if it cannot be written, no primary key is left behind on its own.
[IO.File]::WriteAllText($BackupFile,("YUMRAM update signing BACKUP private key (ECDSA P-256, EccPrivateBlob, base64). Keep offline.`r`n"+[Convert]::ToBase64String($backup.Private)+"`r`n"))
$enc=[Security.Cryptography.ProtectedData]::Protect($primary.Private,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
[IO.File]::WriteAllBytes($primaryFile,$enc)
[Array]::Clear($primary.Private,0,$primary.Private.Length); [Array]::Clear($backup.Private,0,$backup.Private.Length)
"Primary key saved (encrypted for $env:USERNAME): $primaryFile"
"Backup key written to: $BackupFile  <- move it offline and delete it from this PC"
''
'Public keys for Core\Updates.ps1:'
"    '$($primary.Public)'   # primary"
"    '$($backup.Public)'   # backup (offline)"
