#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.7 (issue #9): signed update manifests. A valid signature by a trusted key is accepted; tampering, a missing or
# broken signature, a foreign key, another version (replay of an old manifest) or a missing file are all refused.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
$failures=0
function Assert-That { param([bool]$Condition,[string]$Message) if($Condition){ Write-Host "PASS $Message" } else { Write-Host "FAIL $Message"; $script:failures++ } }
function Get-ThrownText { param([scriptblock]$Block) try{ & $Block; return '' }catch{ return $_.Exception.Message } }

. (Join-Path $repoRoot 'Core\Updates.ps1')

function New-TestKey {
    $p=New-Object Security.Cryptography.CngKeyCreationParameters; $p.ExportPolicy=[Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $k=[Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,[NullString]::Value,$p)
    return [pscustomobject]@{ Key=$k; Public=[Convert]::ToBase64String($k.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)) }
}
function New-TestSignature { param($K,[string]$Text)
    $ec=New-Object Security.Cryptography.ECDsaCng($K.Key); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
    try{ return [Convert]::ToBase64String($ec.SignData([Text.Encoding]::UTF8.GetBytes((ConvertTo-YumCanonicalManifest -Text $Text)))) }finally{ $ec.Dispose() } }

$good=New-TestKey; $other=New-TestKey
$keys=@($good.Public)
$zipHash=('ab'*32); $setupHash=('cd'*32)
$text="YUMRAM update manifest v1`nversion: 9.9.9`nfile: YUMRAM-9.9.9.zip`nsha256: $zipHash`nfile: YUMRAM-Setup-9.9.9.exe`nsha256: $setupHash`n"
$sig=New-TestSignature $good $text

# --- the built-in keys
Assert-That (@($script:YumUpdateSigningKeys).Count -ge 2) 'Two update keys are built in (everyday + offline backup)'
foreach($k in @($script:YumUpdateSigningKeys)){
    $ck=$null; try{ $ck=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($k),[Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob); Assert-That ($ck.Algorithm.Algorithm -eq 'ECDSA_P256') 'A built-in key is an ECDSA P-256 public key' }
    catch{ Assert-That $false "A built-in key does not load: $($_.Exception.Message)" }finally{ if($ck){$ck.Dispose()} }
}
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature $sig)) 'A test key is not trusted by the built-in keys'

# --- accepted
Assert-That (Test-YumUpdateSignature -ManifestText $text -Signature $sig -Keys $keys) 'A valid signature is accepted'
Assert-That (Test-YumUpdateSignature -ManifestText ($text.Replace("`n","`r`n")+"`r`n") -Signature $sig -Keys $keys) 'Line endings (git) do not change what is signed'
Assert-That (Test-YumUpdateSignature -ManifestText $text -Signature $sig -Keys @($other.Public,$good.Public)) 'Any trusted key may sign (backup key)'
$h=Confirm-YumUpdateManifest -Version '9.9.9' -ZipName 'YUMRAM-9.9.9.zip' -ManifestText $text -Signature $sig -Keys $keys
Assert-That ($h -eq $zipHash.ToUpperInvariant()) 'The signed SHA-256 of the zip is returned'

# --- refused
Assert-That (-not (Test-YumUpdateSignature -ManifestText ($text.Replace($zipHash,('ef'*32))) -Signature $sig -Keys $keys)) 'A changed hash breaks the signature'
Assert-That (-not (Test-YumUpdateSignature -ManifestText ($text.Replace('9.9.9','9.9.8')) -Signature $sig -Keys $keys)) 'A changed version breaks the signature'
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature (New-TestSignature $other $text) -Keys $keys)) 'A signature by a foreign key is refused'
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature '' -Keys $keys)) 'A missing signature is refused'
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature 'not base64!!' -Keys $keys)) 'A broken signature is refused'
$b=[Convert]::FromBase64String($sig); $b[10]=$b[10] -bxor 1
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature ([Convert]::ToBase64String($b)) -Keys $keys)) 'A flipped bit in the signature is refused'
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature $sig -Keys @())) 'No trusted key means nothing is accepted'
Assert-That (-not (Test-YumUpdateSignature -ManifestText $text -Signature $sig -Keys @('AAAA'))) 'A broken key is ignored'

$old="YUMRAM update manifest v1`nversion: 9.9.8`nfile: YUMRAM-9.9.8.zip`nsha256: $zipHash`n"; $oldSig=New-TestSignature $good $old
Assert-That ((Get-ThrownText { Confirm-YumUpdateManifest -Version '9.9.9' -ZipName 'YUMRAM-9.9.9.zip' -ManifestText $old -Signature $oldSig -Keys $keys }) -match 'for version 9\.9\.8, not 9\.9\.9') 'A validly signed manifest of another version (replay/downgrade) is refused'
Assert-That ((Get-ThrownText { Confirm-YumUpdateManifest -Version '9.9.9' -ZipName 'YUMRAM-9.9.9b.zip' -ManifestText $text -Signature $sig -Keys $keys }) -match 'does not list') 'A file the manifest does not list is refused'
Assert-That ((Get-ThrownText { Confirm-YumUpdateManifest -Version '9.9.9' -ZipName 'YUMRAM-9.9.9.zip' -ManifestText $text -Signature (New-TestSignature $other $text) -Keys $keys }) -match 'does not check out') 'A foreign signature gives a plain reason'
foreach($bad in @("YUMRAM update manifest v2`nversion: 9.9.9`nfile: a.zip`nsha256: $zipHash", "YUMRAM update manifest v1`nversion: 9.9`nfile: a.zip`nsha256: $zipHash", "YUMRAM update manifest v1`nversion: 9.9.9`nfile: ..\a.zip`nsha256: $zipHash", "YUMRAM update manifest v1`nversion: 9.9.9`nfile: a.zip`nsha256: XYZ", "YUMRAM update manifest v1`nversion: 9.9.9`nfile: a.zip`nsha256: $zipHash`nfile: a.zip`nsha256: $zipHash")){
    Assert-That ((Get-ThrownText { ConvertFrom-YumUpdateManifest -Text $bad }) -ne '') ('A malformed manifest is refused: ' + ($bad -split "`n")[(($bad -split "`n").Count-1)])
}

# --- the updater refuses to install without a valid signature (offline: file: URLs)
$work=Join-Path $env:TEMP ('yum-updsig-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $work | Out-Null
try{
    $script:Yum=@{ Config=@{ UpdateSignatureBaseUrl=([uri]$work).AbsoluteUri } }
    $m=Get-YumUpdateManifestUrls -Version '9.9.9'
    Assert-That ($m.Manifest -like '*/YUMRAM-9.9.9.manifest' -and $m.Signature -like '*/YUMRAM-9.9.9.manifest.sig') 'Manifest and signature addresses'
    $script:Yum.Config.Remove('UpdateSignatureBaseUrl'); $d=Get-YumUpdateManifestUrls -Version '1.2.3'
    Assert-That ($d.Manifest -eq 'https://raw.githubusercontent.com/bmjsoftware/YumRam/main/Signatures/YUMRAM-1.2.3.manifest') 'Signatures come from the repository by default'
    $script:Yum.Config.UpdateSignatureBaseUrl=([uri]$work).AbsoluteUri
    Assert-That ((Get-ThrownText { Confirm-YumUpdateManifest -Version '9.9.9' -ZipName 'YUMRAM-9.9.9.zip' -Keys $keys }) -match 'not signed yet') 'No signature published yet: wait, install nothing'
    [IO.File]::WriteAllText((Join-Path $work 'YUMRAM-9.9.9.manifest'),$text); [IO.File]::WriteAllText((Join-Path $work 'YUMRAM-9.9.9.manifest.sig'),$sig)
    Assert-That ((Confirm-YumUpdateManifest -Version '9.9.9' -ZipName 'YUMRAM-9.9.9.zip' -Keys $keys) -eq $zipHash.ToUpperInvariant()) 'A published signature is fetched and checked'
    $script:Yum['TestUpdateSigningKeys']=@($good.Public)
    Assert-That (@(Get-YumTrustedUpdateKeys) -contains $good.Public -and @(Get-YumTrustedUpdateKeys).Count -eq (@($script:YumUpdateSigningKeys).Count+1)) 'Tests can add a key at run time only (never from config.json)'
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Updates.ps1'))
    Assert-That ($src -notmatch "Config\[\s*'TestUpdateSigningKeys'" -and $src -notmatch "Config\.TestUpdateSigningKeys") 'Trusted keys never come from the settings file'
    Assert-That ($src -match 'Confirm-YumUpdateManifest -Version') 'Install-YumUpdate checks the signed manifest'
}finally{ Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue; $good.Key.Dispose(); $other.Key.Dispose() }

if($failures){ Write-Host "UpdateSignatureTest FAILED ($failures)."; exit 1 }
Write-Host 'UpdateSignatureTest PASSED.'
