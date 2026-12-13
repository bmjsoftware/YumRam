# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
#
# 5.28.4 (GitHub #11): signs the daily threat database. Run by .github/workflows/threat-db.yml after the build.
# The private key comes from the THREATDB_SIGNING_KEY secret (an ECDSA P-256 private key blob, base64) - its own key,
# not the update-signing key, which never leaves the maintainer's PC. Writes yumram-threat-db.sig:
#     YUMRAM threat database v1
#     sha256: <SHA-256 of yumram-threat-db.zip>
#     built: <UTC time, yyyy-MM-ddTHH:mm:ssZ>
#     signature: <base64 ECDSA P-256/SHA-256 signature of the three lines above, LF-joined with a final LF>
# YUMRAM (Core\ClamAv.ps1, Confirm-YumThreatDbSignature) checks it before installing. 5.28.8 (QA): without the secret the
# run fails and nothing is published - YUMRAM refuses an unsigned database anyway, and keeps the one it has.
param([Parameter(Mandatory=$true)][string]$Zip,[string]$OutFile,[string]$KeyBase64=$env:THREATDB_SIGNING_KEY,[datetime]$Built=[datetime]::UtcNow)
$ErrorActionPreference='Stop'
if(-not $OutFile){ $OutFile=Join-Path (Split-Path -Parent $Zip) 'yumram-threat-db.sig' }
if([string]::IsNullOrWhiteSpace($KeyBase64)){ throw 'THREATDB_SIGNING_KEY is not set - the threat database is not signed, so it is not published (YUMRAM would refuse it).' }
$sha=(Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash.ToLowerInvariant()
$body="YUMRAM threat database v1`nsha256: $sha`nbuilt: $($Built.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))`n"
$key=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($KeyBase64.Trim()),[Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob)
try{
    if($key.Algorithm.Algorithm -ne 'ECDSA_P256'){ throw 'THREATDB_SIGNING_KEY is not an ECDSA P-256 key.' }
    $ec=New-Object Security.Cryptography.ECDsaCng($key); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
    try{
        $sig=$ec.SignData([Text.Encoding]::UTF8.GetBytes($body))
        if(-not $ec.VerifyData([Text.Encoding]::UTF8.GetBytes($body),$sig)){ throw 'The new signature does not verify.' }
    } finally { $ec.Dispose() }
} finally { $key.Dispose() }
[IO.File]::WriteAllText($OutFile,($body+'signature: '+[Convert]::ToBase64String($sig)+"`n"),(New-Object Text.UTF8Encoding($false)))
Write-Host ('Signed the threat database ({0}).' -f $sha)
