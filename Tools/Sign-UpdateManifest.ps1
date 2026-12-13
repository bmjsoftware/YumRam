#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Signs a published YUMRAM release for the updater (issue #9). Run it on the maintainer's PC after the release workflow
has published the files, then commit and push Signatures\. Until then installed YUMRAMs wait ("not signed yet").

  1. downloads the release's zip and setup from GitHub and hashes them here (GitHub's own digest must agree);
  2. writes Signatures\YUMRAM-<version>.manifest (version, file names, SHA-256);
  3. signs it with the primary update key (or -BackupKeyFile) and checks the signature against the keys built into
     Core\Updates.ps1, so a release is never signed with a key YUMRAM would not trust.

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Sign-UpdateManifest.ps1 -Version 5.27.7
#>
param([Parameter(Mandatory=$true)][string]$Version,[string]$BackupKeyFile,[string]$Repository='bmjsoftware/YumRam')
$ErrorActionPreference='Stop'
if($Version -notmatch '^\d+\.\d+\.\d+$'){ throw "Not a version: $Version" }
Add-Type -AssemblyName System.Security
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'Core\Updates.ps1')
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$rel=Invoke-RestMethod -Uri ("https://api.github.com/repos/{0}/releases/tags/v{1}" -f $Repository,$Version) -Headers @{'User-Agent'='YUMRAM-Release-Signing'}
$want=@(('YUMRAM-{0}.zip' -f $Version),('YUMRAM-Setup-{0}.exe' -f $Version))
$tmp=Join-Path $env:TEMP ('yumram-sign-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $tmp | Out-Null
$lines=New-Object Collections.Generic.List[string]
$lines.Add($script:YumUpdateManifestHeader); $lines.Add('version: '+$Version)
$files=@()
try{
    foreach($n in $want){
        $a=$rel.assets | Where-Object { $_.name -eq $n } | Select-Object -First 1
        if(-not $a){ throw "The release has no $n." }
        $f=Join-Path $tmp $n
        Invoke-WebRequest -UseBasicParsing -Uri $a.browser_download_url -OutFile $f
        $h=(Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant()
        if([string]$a.digest -ne ('sha256:'+$h)){ throw "$n downloaded with SHA-256 $h, but GitHub lists $($a.digest). Not signed." }
        $lines.Add('file: '+$n); $lines.Add('sha256: '+$h)
        "$n  $h"
        $files+=$f
    }
    # 5.28.8 (QA safety item): never sign what GitHub serves on its word alone - it must match a build of the tag made
    # here (in a temporary worktree; this checkout, its branch and uncommitted work are never touched).
    & (Join-Path $PSScriptRoot 'Test-ReleaseMatchesTag.ps1') -Zip $files[0] -Setup $files[1] -Version $Version
}finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
$text=(ConvertTo-YumCanonicalManifest -Text (($lines.ToArray()) -join "`n"))

if($BackupKeyFile){ $blob=[Convert]::FromBase64String(@(Get-Content -LiteralPath $BackupKeyFile)[1].Trim()) }
else{
    $kf=Join-Path $env:APPDATA 'BMJ Software\YUMRAM update signing\primary.key'
    if(-not (Test-Path -LiteralPath $kf)){ throw "No primary update key on this PC ($kf). Use -BackupKeyFile, or create keys with Tools\New-UpdateSigningKey.ps1." }
    $blob=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($kf),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
}
$key=[Security.Cryptography.CngKey]::Import($blob,[Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob)
[Array]::Clear($blob,0,$blob.Length)
try{ $ec=New-Object Security.Cryptography.ECDsaCng($key); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256; $sig=[Convert]::ToBase64String($ec.SignData([Text.Encoding]::UTF8.GetBytes($text))); $ec.Dispose() }
finally{ $key.Dispose() }
if(-not (Test-YumUpdateSignature -ManifestText $text -Signature $sig)){ throw 'The signature does not verify against the keys in Core\Updates.ps1 - wrong key file? Nothing written.' }

$out=Join-Path $root 'Signatures'; New-Item -ItemType Directory -Path $out -Force | Out-Null
$utf8=New-Object Text.UTF8Encoding($false)
$mf=Join-Path $out ('YUMRAM-{0}.manifest' -f $Version)
[IO.File]::WriteAllText($mf,$text,$utf8); [IO.File]::WriteAllText($mf+'.sig',$sig+"`n",$utf8)
''
"Signed: $mf (+ .sig). Commit and push Signatures\ so installed YUMRAMs can update."
