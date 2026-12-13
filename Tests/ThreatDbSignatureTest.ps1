# 5.28.4 (GitHub #11): the daily threat database is signed by the build (Tools\Sign-ThreatDb.ps1) and checked by
# YUMRAM before it is installed (Core\ClamAv.ps1). A throw-away key stands in for the THREATDB_SIGNING_KEY secret.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
function Assert-Refused([scriptblock]$Do,[string]$Pattern,[string]$Message){ $err=''; try{ & $Do | Out-Null }catch{ $err=$_.Exception.Message }; Assert-That ($err -match $Pattern) ("{0} (got: '{1}')" -f $Message,$err) }
function New-TestKey { $p=New-Object Security.Cryptography.CngKeyCreationParameters; $p.ExportPolicy=[Security.Cryptography.CngExportPolicies]::AllowPlaintextExport; $k=[Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,[NullString]::Value,$p); try{ [pscustomobject]@{Private=[Convert]::ToBase64String($k.Export([Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob));Public=[Convert]::ToBase64String($k.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))} } finally { $k.Dispose() } }
$tmp=Join-Path ([IO.Path]::Combine($env:LOCALAPPDATA,'Temp')) ('yum-tdbsig-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
try{
    $signer=Join-Path $repoRoot 'Tools\Sign-ThreatDb.ps1'
    $zip=Join-Path $tmp 'yumram-threat-db.zip'; [IO.File]::WriteAllBytes($zip,[byte[]](1..200))
    $sha=(Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    $k=New-TestKey; $other=New-TestKey

    # The build: no secret = the run stops and nothing is written or published (5.28.8, QA); with the secret = a signature file.
    $err=''; try{ & $signer -Zip $zip -KeyBase64 '' | Out-Null }catch{ $err=$_.Exception.Message }
    Assert-That ($err -match 'not published' -and -not (Test-Path (Join-Path $tmp 'yumram-threat-db.sig'))) ('Without the secret the build stops and no signature file is written: '+$err)
    & $signer -Zip $zip -KeyBase64 $k.Private -Built ([datetime]'2026-12-10T03:17:00Z') | Out-Null
    $sig=[IO.File]::ReadAllText((Join-Path $tmp 'yumram-threat-db.sig'))
    Assert-That ($sig -match "^YUMRAM threat database v1`nsha256: $sha`nbuilt: 2026-12-10T03:17:00Z`nsignature: ") ('Signature file in the expected form: '+$sig)

    # A good signature checks out and gives the build time.
    $b=Confirm-YumThreatDbSignature -Text $sig -Sha $sha -Keys @($k.Public)
    Assert-That ($b -eq [datetime]::SpecifyKind([datetime]'2026-12-10T03:17:00',[DateTimeKind]::Utc)) ('Build time read: {0:o}' -f $b)
    Assert-That ([datetime](Confirm-YumThreatDbSignature -Text ($sig.Replace("`n","`r`n")) -Sha $sha -Keys @($k.Public)) -eq $b) 'CRLF line endings (git) do not break it.'

    # Refused: foreign key, another download, changed build time, damaged or missing parts, a future build time.
    Assert-Refused { Confirm-YumThreatDbSignature -Text $sig -Sha $sha -Keys @($other.Public) } 'does not check out' 'A signature by another key is refused.'
    Assert-Refused { Confirm-YumThreatDbSignature -Text $sig -Sha ('0'*64) -Keys @($k.Public) } 'another download' 'A signature for another zip is refused.'
    Assert-Refused { Confirm-YumThreatDbSignature -Text ($sig.Replace('2026-12-10T03:17:00Z','2026-12-11T03:17:00Z')) -Sha $sha -Keys @($k.Public) } 'does not check out' 'A changed build time is refused.'
    Assert-Refused { Confirm-YumThreatDbSignature -Text ($sig -replace 'signature: \S+','signature: AAAA') -Sha $sha -Keys @($k.Public) } 'damaged' 'A damaged signature is refused.'
    Assert-Refused { Confirm-YumThreatDbSignature -Text (($sig -split "`n")[0..2] -join "`n") -Sha $sha -Keys @($k.Public) } 'expected form' 'A signature file without its signature line is refused.'
    Assert-Refused { Confirm-YumThreatDbSignature -Text ("# note`n"+$sig) -Sha $sha -Keys @($k.Public) } 'expected form' 'Extra lines are refused.'
    & $signer -Zip $zip -KeyBase64 $k.Private -Built ([datetime]::UtcNow.AddDays(5)) | Out-Null
    $future=[IO.File]::ReadAllText((Join-Path $tmp 'yumram-threat-db.sig'))
    Assert-Refused { Confirm-YumThreatDbSignature -Text $future -Sha $sha -Keys @($k.Public) } 'future' 'A build time days ahead is refused.'

    # The policy (5.28.8): an unsigned database is refused every time, from the very first run; never go back to an older one.
    $saved=$script:YumThreatDbSigningKeys
    try{
        $script:YumThreatDbSigningKeys=@($k.Public)
        Assert-Refused { Test-YumThreatDbSignaturePolicy -SigText '' -Sha $sha -LastBuilt '' } 'no valid signature' 'Before any signed database: an unsigned one is refused too.'
        Assert-Refused { Test-YumThreatDbSignaturePolicy -SigText '' -Sha $sha -LastBuilt '2026-12-09T03:17:00.0000000Z' } 'no valid signature' 'After a signed one: an unsigned database is refused.'
        $p=Test-YumThreatDbSignaturePolicy -SigText $sig -Sha $sha -LastBuilt '2026-12-09T03:17:00.0000000Z'
        Assert-That ($p.Signed -and $p.Built -eq $b) 'A newer signed database is accepted.'
        Assert-Refused { Test-YumThreatDbSignaturePolicy -SigText $sig -Sha $sha -LastBuilt '2026-12-11T03:17:00.0000000Z' } 'older' 'An older signed database is refused (no rollback).'
        Assert-Refused { Test-YumThreatDbSignaturePolicy -SigText $sig -Sha ('1'*64) -LastBuilt '' } 'another download' 'A signature that does not match the download is refused even the first time.'
        # CEO (5.28.8): a fresh install or a reset - a clean settings folder, no database seen yet - refuses an unsigned
        # download, and nothing is written; a signed one is accepted there.
        $savedDir=$script:Yum.ConfigDirectory
        $clean=Join-Path $tmp 'clean-settings'; New-Item -ItemType Directory $clean | Out-Null
        try{
            $script:Yum.ConfigDirectory=$clean
            Assert-That ($null -eq (Get-YumClamAvState)) 'The clean settings folder has no threat database state.'
            Assert-Refused { Test-YumThreatDbDownload -SigText '' -Sha $sha } 'no valid signature' 'Fresh install: an unsigned download is refused.'
            Assert-Refused { Test-YumThreatDbDownload -SigText ($sig -replace 'signature: \S+','signature: AAAA') -Sha $sha } 'damaged' 'Fresh install: a damaged signature is refused.'
            Assert-That (@(Get-ChildItem -LiteralPath $clean -Recurse -File).Count -eq 0) 'Nothing was written for a refused download.'
            $p=Test-YumThreatDbDownload -SigText $sig -Sha $sha
            Assert-That ($p.Signed -and $p.Built -eq $b) 'Fresh install: a signed download is accepted.'
            # CEO (5.28.8): no threat list yet = said plainly (Security page, scan result, health check) with Try now,
            # and it tries again by itself every 30 minutes - never looks fully protected.
            $note=Get-YumThreatDbMissingNote
            Assert-That ($note -eq 'The threat list hasn''t downloaded yet; YUMRAM will try again when you''re online.') ('Fresh install: the plain note is shown ({0}).' -f $note)
            [IO.File]::WriteAllText((Join-Path (Get-YumThreatDbFolder) 'yumram-threat-db.json'),'{"Version":"2026.12.13","RuleFiles":3,"Hashes":10,"Built":"2026-12-13T03:00:00Z"}')
            Assert-That ((Get-YumThreatDbMissingNote) -eq '') 'Once a threat list is installed the note goes away.'        } finally { $script:Yum.ConfigDirectory=$savedDir }
        $secSrc=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1')); $hcSrc=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\HealthCheck.ps1'))
        Assert-That ($secSrc.Contains("`$ui.ClamUpdate.Content=`$(if(`$null -eq `$ti){'Try now'}") -and $secSrc.Contains("not fully protected yet. {0} Press Try now.") -and $secSrc.Contains("'Threat list missing'")) 'Security page: no threat list = plain words and Try now.'
        Assert-That ($secSrc.Contains("if(`$miss -and -not `$r.Message){ `$st.Message+=(' Not a full check: {0}' -f `$miss) }") -and $secSrc.Contains("nothing found, but the threat list hasn''t downloaded yet") -and $secSrc.Contains("' Not a full check: '+`$mn")) 'A scan without the threat list says it was not a full check (result, toast, tray).'
        Assert-That ($secSrc.Contains("-ge `$(if(`$noDb){0.5}else{6})")) 'With no threat list it tries again every 30 minutes by itself.'
        Assert-That ($hcSrc.Contains("'The threat list hasn''t downloaded yet' 'Warning' 'YUMRAM will try again when you''re online.'") -and $hcSrc.Contains("`$hi.ActionText='Try now ›'")) 'Health check: no threat list = plain words and Try now.'        # Update-YumThreatDb runs that check on every download, with nothing that lets an unsigned one through.
        $fn=(Get-Command Update-YumThreatDb).Definition
        Assert-That ($fn.Contains('$pol=Test-YumThreatDbDownload -SigText $sigText -Sha $sha') -and $fn.IndexOf('Test-YumThreatDbDownload') -lt $fn.IndexOf('Install-YumThreatDbZip -Zip $zip') -and $fn -notmatch 'SignedSeen \$') 'Update-YumThreatDb checks the signature before installing, every time.'
    } finally { $script:YumThreatDbSigningKeys=$saved }

    # The keys built in: the database key and both update keys, all P-256 public keys.
    Assert-That (@($script:YumThreatDbSigningKeys).Count -eq 3) 'Three trusted keys.'
    foreach($pk in $script:YumThreatDbSigningKeys){ $ck=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($pk),[Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob); try{ Assert-That ($ck.Algorithm.Algorithm -eq 'ECDSA_P256') 'Each trusted key is ECDSA P-256.' } finally { $ck.Dispose() } }
    $wf=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\threat-db.yml'))
    Assert-That ($wf -match 'Sign-ThreatDb\.ps1' -and $wf -match 'secrets\.THREATDB_SIGNING_KEY' -and $wf -match 'yumram-threat-db\.sig') 'The daily build signs and publishes the signature.'
    Assert-That ($wf.Contains("if (-not (Test-Path dist\threat-db\yumram-threat-db.sig)) { throw 'No signature - nothing is published.' }") -and $wf.IndexOf('yumram-threat-db.sig)) { throw') -lt $wf.IndexOf('gh release create threat-db') -and $wf.IndexOf('gh release create threat-db') -lt $wf.IndexOf('gh release upload threat-db')) 'The daily build never publishes an unsigned database.'
    'ThreatDbSignatureTest passed'
}
finally{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
