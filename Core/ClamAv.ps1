#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Virus-scan plumbing for YUMRAM's own scanner (Core\YumScan.ps1): the daily threat database, scan targets, USB
# checks and the quarantine. 5.19.0-5.27.7 also downloaded and ran ClamAV; 5.27.8 retired it (user: "it should just
# be our antivirus") - YUMRAM no longer downloads, updates or runs ClamAV, and Remove-YumOldClamAv deletes the copy an
# earlier version left behind. The folder keeps its old name (clamav) so the quarantine and state stay where they were.


# Get-YumClamAvPaths (the quarantine and scan-state folders) is in Core\Config.ps1 since 5.28.9, so Guard in the
# controller worker can find the quarantine folder too.

function Get-YumOldClamAvInfo {
    # 5.27.8 (user: "it should just be our antivirus"): the ClamAV copy an earlier YUMRAM installed (engine + virus list),
    # or $null. A ClamAV you installed yourself (Program Files) is yours and is not offered for removal.
    $base=Join-Path $script:Yum.ConfigDirectory 'clamav'
    $parts=@((Join-Path $base 'engine'),(Join-Path $base 'database')) | Where-Object { [IO.Directory]::Exists($_) }
    $bytes=0L; $files=0
    foreach($p in $parts){ try{ foreach($f in [IO.Directory]::EnumerateFiles($p,'*',[IO.SearchOption]::AllDirectories)){ try{ $bytes+=(New-Object IO.FileInfo $f).Length; $files++ }catch{} } }catch{} }
    if(-not $files){ return $null }
    return [pscustomobject]@{Folders=@($parts);Bytes=$bytes;Files=$files}
}

function Remove-YumOldClamAv {
    # Deletes the old ClamAV engine and virus list. The quarantine (clamav\quarantine) is kept: files you quarantined
    # can still be restored or deleted on the Security page.
    $info=Get-YumOldClamAvInfo
    if($null -eq $info){ return [pscustomobject]@{Success=$true;Message='ClamAV is already removed.'} }
    $busy=@(Get-Process -Name clamscan,freshclam,clamd -ErrorAction SilentlyContinue | Where-Object { try{ ([string][YumRamProcActivity]::ImagePath($_.Id)).StartsWith($script:Yum.ConfigDirectory,[StringComparison]::OrdinalIgnoreCase) }catch{ $false } })
    if($busy.Count){ return [pscustomobject]@{Success=$false;Message='ClamAV is still running a scan or an update - try again in a minute.'} }
    foreach($p in $info.Folders){ Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue }
    # state.json stays: it also records the threat database's updates.
    foreach($f in 'freshclam.conf','last-scan.txt'){ $x=Join-Path (Join-Path $script:Yum.ConfigDirectory 'clamav') $f; if([IO.File]::Exists($x)){ Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue } }
    $left=Get-YumOldClamAvInfo
    try{ Write-YumLog ('Old ClamAV removed: {0:N0} MB freed{1}.' -f ($info.Bytes/1MB),$(if($left){' (some files were in use)'}else{''})) }catch{}
    if($left){ return [pscustomobject]@{Success=$false;Message='Some ClamAV files are in use - restart the PC and try again.'} }
    return [pscustomobject]@{Success=$true;Message=('ClamAV removed - {0:N0} MB freed. YUMRAM''s own scanner does all scanning; your quarantine is kept.' -f ($info.Bytes/1MB))}
}

function Invoke-YumOldClamAvCleanup {
    # 5.27.9 (user: "remove clam av we dont need it anymore"): the old ClamAV copy is removed by itself, once, a minute
    # after start - no button to find. The quarantine is kept. Tries again on the next start if a file was in use.
    if([bool]$script:Yum['OldClamAvDone']){ return }
    if($null -eq $script:Yum['OldClamAvStart']){ $script:Yum['OldClamAvStart']=Get-Date; return }
    if(((Get-Date)-[datetime]$script:Yum['OldClamAvStart']).TotalSeconds -lt 60){ return }
    $script:Yum['OldClamAvDone']=$true
    if($null -eq (Get-YumOldClamAvInfo)){ return }
    $r=Remove-YumOldClamAv
    if($r.Success){ try{ Show-YumToast -Text ([string]$r.Message) }catch{} }
}
function Get-YumClamAvState {
    $p=Get-YumClamAvPaths
    try{ if([IO.File]::Exists($p.State)){ return (Get-Content -LiteralPath $p.State -Raw | ConvertFrom-Json) } }catch{}
    return $null
}

function Set-YumClamAvState {
    param([hashtable]$Values)
    $p=Get-YumClamAvPaths
    $s=[ordered]@{}; $old=Get-YumClamAvState
    if($old){ foreach($pr in $old.PSObject.Properties){ $s[$pr.Name]=$pr.Value } }
    foreach($k in $Values.Keys){ $s[$k]=$Values[$k] }
    try{ ([pscustomobject]$s | ConvertTo-Json -Depth 4) | Set-Content -LiteralPath $p.State -Encoding UTF8 }catch{}
}

# 5.27.2 (user: "create our own base from these open sources"): YUMRAM's own threat database - malware rules built and
# false-alarm-tested every day on GitHub (Tools\Build-ThreatDb.ps1), loaded by YUMRAM's own scanner.
$script:YumThreatDbApi='https://api.github.com/repos/bmjsoftware/YumRam/releases/tags/threat-db'
# 5.28.4 (GitHub #11): the daily threat database is signed (Tools\Sign-ThreatDb.ps1, the THREATDB_SIGNING_KEY secret in
# GitHub Actions). Trusted: the database key, and the two update-signing keys (Core\Updates.ps1) so the maintainer can
# sign a database by hand if the build key is ever lost. A signed database is installed only when its signature, its
# SHA-256 and its build time check out and it is not older than the one installed. 5.28.8: an unsigned database is
# refused every time, from the very first run (it used to be accepted until a signed one had been seen, so a fresh
# install or a reset was open). The database already on the PC stays in use until a signed one arrives.
$script:YumThreatDbSigningKeys=@(
    'RUNTMSAAAAAEJ4R/4aT9BxMxy4BibZUt/8C0vgMUfhYS0pOKCmk39ROS/daaebl/1X0OHYZ05ajROb0njD62Ma3dN97kqncw',   # threat-db build key (GitHub secret)
    'RUNTMSAAAACe0LpB+cszfVmALJgsn7HPgls35zoh/pRnESnIF94lz5pSW83O/j5v90yL+eHMpETOpCp62u71BKQwCvl5HM0W',   # update key (maintainer's PC)
    'RUNTMSAAAABDwvwupbcZkumJUgUXpLC19qTttgtKi/77EyEkqvaO3tAUVWQhBb1SBkNK/GRNOcZdTeKia7CouIGsNjbTXKrN'    # update backup key (offline)
)
function Confirm-YumThreatDbSignature {
    # Returns the signed build time (UTC) when $Text is a valid signature file for a zip with SHA-256 $Sha; throws a
    # plain-words reason otherwise.
    param([string]$Text,[string]$Sha,[string[]]$Keys=$script:YumThreatDbSigningKeys)
    $lines=@(([string]$Text) -split "`r?`n" | Where-Object { $_ -ne '' })
    if($lines.Count -ne 4 -or $lines[0] -ne 'YUMRAM threat database v1' -or $lines[1] -notmatch '^sha256: ([0-9a-f]{64})$'){ throw 'The threat database signature is not in the expected form.' }
    $signedSha=$Matches[1]
    if($lines[2] -notmatch '^built: (\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)$'){ throw 'The threat database signature has no valid build time.' }
    $built=[datetime]::ParseExact($Matches[1],'yyyy-MM-ddTHH:mm:ssZ',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal)
    if($lines[3] -notmatch '^signature: ([A-Za-z0-9+/=]+)$'){ throw 'The threat database signature line is missing.' }
    $sig=$null; try{ $sig=[Convert]::FromBase64String($Matches[1]) }catch{}
    if($null -eq $sig -or $sig.Length -ne 64){ throw 'The threat database signature is damaged.' }
    $data=[Text.Encoding]::UTF8.GetBytes((($lines[0..2]) -join "`n")+"`n")
    $ok=$false
    foreach($k in @($Keys)){
        $key=$null; $ec=$null
        try{
            $key=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($k),[Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
            if($key.Algorithm.Algorithm -ne 'ECDSA_P256'){ continue }
            $ec=New-Object Security.Cryptography.ECDsaCng($key); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
            if($ec.VerifyData($data,$sig)){ $ok=$true; break }
        }catch{}finally{ if($ec){$ec.Dispose()}; if($key){$key.Dispose()} }
    }
    if(-not $ok){ throw 'The threat database signature does not check out - not installed.' }
    if($signedSha -ne ([string]$Sha).ToLowerInvariant()){ throw 'The threat database signature is for another download - not installed.' }
    if($built -gt [datetime]::UtcNow.AddDays(2)){ throw 'The threat database signature has a build time in the future - not installed.' }
    return $built
}
function Test-YumThreatDbSignaturePolicy {
    # Decides about one download: $SigText ('' = none published or it could not be fetched), $Sha of the zip, and the
    # build time of the one installed before ($LastBuilt). Returns @{Signed;Built}; throws a plain-words reason to refuse it.
    param([string]$SigText,[string]$Sha,[string]$LastBuilt)
    if([string]::IsNullOrWhiteSpace($SigText)){ throw 'This threat database has no valid signature - not installed. YUMRAM tries again at the next update.' }
    $built=Confirm-YumThreatDbSignature -Text $SigText -Sha $Sha
    if($LastBuilt){
        $prev=[datetime]::MinValue
        if([datetime]::TryParse($LastBuilt,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal,[ref]$prev) -and $built -lt $prev){ throw 'This threat database is older than the one installed - not installed.' }
    }
    return [pscustomobject]@{Signed=$true;Built=$built}
}
function Test-YumThreatDbDownload {
    # 5.28.8: the check Update-YumThreatDb runs on every download - the signature policy against what this PC installed
    # before (its last signed build time, from the saved state). Throws a plain-words reason to refuse it.
    param([string]$SigText,[string]$Sha)
    $lastBuilt=''; try{ $st=Get-YumClamAvState; if($st -and $st.PSObject.Properties['ThreatDbBuilt']){ $lastBuilt=[string]$st.ThreatDbBuilt } }catch{}
    return (Test-YumThreatDbSignaturePolicy -SigText $SigText -Sha $Sha -LastBuilt $lastBuilt)
}
function Get-YumThreatDbFolder {
    # 5.27.6: the threat database has its own folder - YUMRAM's own scanner reads it.
    # 5.28.4 (GitHub #11): an update swaps whole folders (threat-db.new -> threat-db, the old one kept as
    # threat-db.previous). When an update stopped between the two renames, the last good database is put back here.
    $d=Join-Path $script:Yum.ConfigDirectory 'threat-db'
    if(-not [IO.Directory]::Exists($d)){
        $prev=$d+'.previous'
        if([IO.Directory]::Exists($prev)){ try{ [IO.Directory]::Move($prev,$d); try{ Write-YumLog 'Threat database: an interrupted update was undone; the last good database is back.' }catch{} }catch{} }
        if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) }
    }
    return $d
}

function Install-YumThreatDbZip {
    # 5.28.4 (GitHub #11): installs a downloaded (SHA-256-checked) threat database all or nothing. The new files are
    # checked first - only YUMRAM's file names, exactly the files the manifest lists, every rule and hash file loads in
    # YUMRAM's scanner - and then the whole folder is swapped in. The database in use stays untouched until the new
    # one is complete; the old one is kept as threat-db.previous (last known good). Throws when nothing was changed.
    param([Parameter(Mandatory=$true)][string]$Zip)
    $live=Get-YumThreatDbFolder; $fresh=$live+'.new'; $prev=$live+'.previous'
    $tmp=Join-Path $env:TEMP ('yum-tdb-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
    try{
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $x=Join-Path $tmp 'x'; [IO.Compression.ZipFile]::ExtractToDirectory($Zip,$x)
        if(@(Get-ChildItem -LiteralPath $x -Directory -Force).Count){ throw 'Unexpected folders in the threat database - not installed.' }
        $files=@(Get-ChildItem -LiteralPath $x -File -Force)
        $bad=@($files | Where-Object { $_.Name -notmatch '^(yumram_[A-Za-z0-9_-]+\.(yar|hsb)|yumram_disabled\.txt|yumram-threat-db\.json)$' })
        if($bad.Count -or -not @($files | Where-Object { $_.Name -eq 'yumram-threat-db.json' }).Count){ throw 'Unexpected files in the threat database - not installed.' }
        $m=$null; try{ $m=[IO.File]::ReadAllText((Join-Path $x 'yumram-threat-db.json')) | ConvertFrom-Json }catch{}
        if($null -eq $m -or -not $m.PSObject.Properties['Version'] -or -not [string]$m.Version){ throw 'The threat database has no readable manifest - not installed.' }
        if($m.PSObject.Properties['Files']){
            $listed=@($m.Files | ForEach-Object { [string]$_ }); $have=@($files | Where-Object { $_.Name -ne 'yumram-threat-db.json' } | ForEach-Object { $_.Name })
            foreach($n in $listed){ if($have -notcontains $n){ throw ('The threat database is incomplete ({0} missing) - not installed.' -f $n) } }
            foreach($n in $have){ if($listed -notcontains $n){ throw ('The threat database has a file its manifest does not list ({0}) - not installed.' -f $n) } }
        }
        $rules=@($files | Where-Object { $_.Name -match '\.(yar|hsb)$' })
        if(-not $rules.Count){ throw 'The threat database has no rule or hash files - not installed.' }
        if(Get-Command Get-YumScanEngineSource -ErrorAction SilentlyContinue){
            if(-not ('YumScan.Engine' -as [type])){ Add-YumCompiledType -TypeName 'YumScan.Engine' -Source ([IO.File]::ReadAllText((Get-YumScanEngineSource))) -ReferencedAssemblies @('System.IO.Compression') }
            $e=New-Object YumScan.Engine
            foreach($f in $files){
                # Every published rule file loads at least one rule (Tools\Build-ThreatDb.ps1 drops any that do not), every
                # hash file at least one hash; single rules the scanner does not support are skipped and counted, as before.
                $r0=[int]$e.RuleCount; $h0=[int]$e.HashCount
                try{ if($f.Name -eq 'yumram_disabled.txt'){ $e.LoadDisabledFile($f.FullName) } elseif($f.Extension -eq '.hsb'){ $e.LoadHashFile($f.FullName) } elseif($f.Extension -eq '.yar'){ $e.LoadRulesFile($f.FullName) } }
                catch{ throw ('{0} does not load in the scanner ({1}) - not installed.' -f $f.Name,$_.Exception.Message) }
                if(($f.Extension -eq '.yar' -and [int]$e.RuleCount -le $r0) -or ($f.Extension -eq '.hsb' -and [int]$e.HashCount -le $h0)){ throw ('{0} loads nothing in the scanner - not installed.' -f $f.Name) }
            }
            if(([int]$e.RuleCount + [int]$e.HashCount) -le 0){ throw 'The new threat database loads no rules - not installed.' }
        }
        # Build the complete new folder next to the live one (same drive, so the swap is two renames).
        if([IO.Directory]::Exists($fresh)){ [IO.Directory]::Delete($fresh,$true) }
        [void][IO.Directory]::CreateDirectory($fresh)
        foreach($f in $files){ [IO.File]::Copy($f.FullName,(Join-Path $fresh $f.Name)) }
        foreach($keep in @(Get-ChildItem -LiteralPath $live -File -Force | Where-Object { $_.Name -notmatch '^yumram' })){ [IO.File]::Copy($keep.FullName,(Join-Path $fresh $keep.Name)) }   # e.g. extensions.txt
        foreach($f in $files){ $c=Join-Path $fresh $f.Name; if((Get-FileHash -LiteralPath $c -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash){ throw ('{0} was not copied correctly - not installed.' -f $f.Name) } }
        if([IO.Directory]::Exists($prev)){ [IO.Directory]::Delete($prev,$true) }
        # Another program (an antivirus reading the new files, Explorer) can hold a file open for a moment: try a few times.
        $moveDir={ param($a,$b) for($i=1;;$i++){ try{ [IO.Directory]::Move($a,$b); return }catch [IO.IOException]{ if($i -ge 5){ throw }; Start-Sleep -Milliseconds 400 } catch [UnauthorizedAccessException]{ if($i -ge 5){ throw }; Start-Sleep -Milliseconds 400 } } }
        & $moveDir $live $prev
        try{
            $failAt=$null; try{ $failAt=$script:Yum['TestThreatDbFailAt'] }catch{}
            if($failAt -eq 'swap'){ throw 'Test: stopped during the swap.' }
            & $moveDir $fresh $live
        }catch{
            if(-not [IO.Directory]::Exists($live)){ & $moveDir $prev $live }
            throw ('The new threat database could not be put in place ({0}); the previous one is still in use.' -f $_.Exception.Message)
        }
        return $m
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        if([IO.Directory]::Exists($fresh)){ try{ [IO.Directory]::Delete($fresh,$true) }catch{} }
    }
}
function Get-YumThreatDbInfo {
    # What is installed: @{Version;RuleFiles;Hashes;Built} from its manifest, or $null.
    try{ $m=Join-Path (Get-YumThreatDbFolder) 'yumram-threat-db.json'; if([IO.File]::Exists($m)){ return (Get-Content -LiteralPath $m -Raw | ConvertFrom-Json) } }catch{}
    return $null
}
function Get-YumThreatDbMissingNote {
    # 5.28.8 (CEO): with no signed threat database yet (offline, or the download failed or was refused) YUMRAM says so in
    # plain words everywhere it reports the virus scan - it never looks fully protected. '' once one is installed.
    param($Info=(Get-YumThreatDbInfo))
    if($null -ne $Info){ return '' }
    return 'The threat list hasn''t downloaded yet; YUMRAM will try again when you''re online.'
}
function Get-YumBadExtensionListPath {
    # The newest list from the threat database, else the copy that ships with YUMRAM (Core\Rules).
    $d=Join-Path (Get-YumThreatDbFolder) 'extensions.txt'
    if([IO.File]::Exists($d)){ return $d }
    return (Join-Path $PSScriptRoot 'Rules\malicious-extensions.txt')
}

function Test-YumBadExtensionListText {
    # Only comment lines and 32-letter extension IDs (a-p) - anything else and the file is refused.
    param([string]$Text)
    $n=0
    foreach($l in ($Text -split "`r?`n")){ $t=$l.Trim(); if(-not $t -or $t.StartsWith('#')){ continue }; if($t -notmatch '^[a-p]{32}$'){ return 0 }; $n++ }
    return $n
}

function Test-YumListFileIs {
    # Tested. True only when the file is there and holds exactly what that SHA-256 says. An emptied or damaged copy is not
    # "the list we have": it is downloaded again.
    param([string]$Path,[string]$Sha)
    if(-not $Sha -or -not [IO.File]::Exists($Path)){ return $false }
    try{ return ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Sha) }catch{ return $false }
}

function Update-YumBadExtensionList {
    # 5.27.8: the known-malicious browser extension list (MalExt Sentry, CC BY 4.0), published next to the threat database.
    # Downloaded only when it changed, after GitHub's SHA-256 matches; must hold only extension IDs.
    param($Release)
    $a=$Release.assets | Where-Object { [string]$_.name -eq 'yumram-extensions.txt' } | Select-Object -First 1
    if($null -eq $a -or [long]$a.size -gt 5MB){ return $false }
    $sha=''; if([string]$a.digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToLowerInvariant() }; if(-not $sha){ return $false }
    $dest=Join-Path (Get-YumThreatDbFolder) 'extensions.txt'
    $st=Get-YumClamAvState; $have=''; try{ if($st -and $st.PSObject.Properties['ExtListSha']){ $have=[string]$st.ExtListSha } }catch{}
    if($have -eq $sha -and (Test-YumListFileIs -Path $dest -Sha $sha)){ return $false }
    $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'; $wc.Encoding=[Text.Encoding]::UTF8
    $data=$null; try{ $data=$wc.DownloadData([string]$a.browser_download_url) } finally { $wc.Dispose() }
    $got=([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($data)) -replace '-','').ToLowerInvariant()
    if($got -ne $sha){ throw 'The extension list does not match its published SHA-256.' }
    $text=[Text.Encoding]::UTF8.GetString($data)
    if((Test-YumBadExtensionListText -Text $text) -lt 100){ throw 'The extension list is not in the expected format.' }
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dest)); [IO.File]::WriteAllBytes($dest,$data)   # the bytes as published, so the copy can be checked against that SHA-256 later
    Set-YumClamAvState -Values @{ExtListSha=$sha}
    return $true
}

function Test-YumExtensionReasonText {
    # Only comment lines and "<extension id> <reason>" - anything else and the file is refused.
    param([string]$Text)
    $n=0
    foreach($l in ($Text -split "`r?`n")){ $t=$l.Trim(); if(-not $t -or $t.StartsWith('#')){ continue }; if($t -cnotmatch '^[a-p]{32} [a-z-]{3,20}$'){ return 0 }; $n++ }
    return $n
}

function Update-YumExtensionReasons {
    # 5.29.3 (Q-013): why each extension is on that list. A file of its own, because YUMRAM 5.29.2 and older refuse the ID
    # list when it holds anything but IDs. Same rules: only when it changed, only after GitHub's SHA-256 matches.
    param($Release)
    $a=$Release.assets | Where-Object { [string]$_.name -eq 'yumram-extension-reasons.txt' } | Select-Object -First 1
    if($null -eq $a -or [long]$a.size -gt 5MB){ return $false }
    $sha=''; if([string]$a.digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToLowerInvariant() }; if(-not $sha){ return $false }
    $dest=Join-Path (Get-YumThreatDbFolder) 'extension-reasons.txt'
    $st=Get-YumClamAvState; $have=''; try{ if($st -and $st.PSObject.Properties['ExtReasonSha']){ $have=[string]$st.ExtReasonSha } }catch{}
    if($have -eq $sha -and (Test-YumListFileIs -Path $dest -Sha $sha)){ return $false }
    $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'
    $data=$null; try{ $data=$wc.DownloadData([string]$a.browser_download_url) } finally { $wc.Dispose() }
    $got=([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($data)) -replace '-','').ToLowerInvariant()
    if($got -ne $sha){ throw 'The list of reasons does not match its published SHA-256.' }
    $text=[Text.Encoding]::UTF8.GetString($data)
    if((Test-YumExtensionReasonText -Text $text) -lt 100){ throw 'The list of reasons is not in the expected format.' }
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dest)); [IO.File]::WriteAllBytes($dest,$data)
    Set-YumClamAvState -Values @{ExtReasonSha=$sha}
    return $true
}

function ConvertFrom-YumListChecksums {
    # 5.29.3 (Q-108): the published checksum file ("<sha256>  <file>" lines) as a release like the API gives it, so both ways
    # run the same checks. Only the files YUMRAM knows.
    param([string]$Text,[string]$Base)
    $as=New-Object System.Collections.Generic.List[object]
    foreach($m in [regex]::Matches([string]$Text,'(?m)^([0-9a-fA-F]{64})\s+\*?(yumram-threat-db\.zip|yumram-extensions\.txt|yumram-extension-reasons\.txt)\s*$')){
        $as.Add([pscustomobject]@{name=$m.Groups[2].Value;size=0;digest=('sha256:'+$m.Groups[1].Value.ToLowerInvariant());browser_download_url=($Base+'/'+$m.Groups[2].Value)})
    }
    return [pscustomobject]@{assets=$as.ToArray()}
}

function Update-YumExtensionLists {
    # 5.29.3 (Q-108): both extension lists. Returns '' when the list of harmful extensions is the newest one, else why not, and
    # remembers since when (ExtListFailed), so the Security page can say that the list is an old one.
    param($Release)
    $why=''
    $a=@($Release.assets | Where-Object { [string]$_.name -eq 'yumram-extensions.txt' -and [string]$_.digest -match '^sha256:[0-9a-fA-F]{64}$' })
    if(-not $a.Count){ $why='GitHub gave no checksum for it.' }
    else{ try{ [void](Update-YumBadExtensionList -Release $Release) }catch{ $why=ConvertTo-YumPlainError $_ } }
    try{ [void](Update-YumExtensionReasons -Release $Release) }catch{}   # without it YUMRAM says that it has no reason yet
    $since=''; try{ $since=[string](Get-YumClamAvState).ExtListFailed }catch{}
    if(-not $why){ if($since){ Set-YumClamAvState -Values @{ExtListFailed=''} } }
    elseif(-not $since){ Set-YumClamAvState -Values @{ExtListFailed=(Get-Date).ToString('o')} }
    return $why
}

function Get-YumExtListFailedHours {
    # For how many hours the list of harmful extensions could not be brought up to date (0 = it is).
    param([datetime]$Now=(Get-Date))
    try{ $f=[string](Get-YumClamAvState).ExtListFailed; if($f){ return [math]::Max(0.01,($Now-[datetime]$f).TotalHours) } }catch{}
    return 0
}

function ConvertTo-YumPlainError {
    # 5.28.6 (GitHub #38): an error as one plain sentence. Offline, the threat database update, the VPN setup, the
    # connection check and the speed test showed .NET text such as 'Exception calling "DownloadString" with "1"
    # argument(s): ...'. Network trouble says so in plain words; YUMRAM's own messages pass through unchanged.
    # Loaded wherever those run (the window, the Security page's background jobs and the scanner's background work).
    param($ErrorInfo)
    $ex=$null; $text=''
    if($ErrorInfo -is [Management.Automation.ErrorRecord]){ $ex=$ErrorInfo.Exception } elseif($ErrorInfo -is [Exception]){ $ex=$ErrorInfo } else { $text=[string]$ErrorInfo }
    $msgs=New-Object System.Collections.Generic.List[string]; $net=$false; $denied=$false
    for($e=$ex; $null -ne $e; $e=$e.InnerException){
        $msgs.Add([string]$e.Message)
        if($e -is [UnauthorizedAccessException] -or [int64]$e.HResult -eq -2147024891){ $denied=$true }   # 0x80070005
        if($e -is [Net.WebException] -or $e -is [Net.Sockets.SocketException] -or $e.GetType().FullName -in 'System.Net.Http.HttpRequestException','System.Threading.Tasks.TaskCanceledException','System.TimeoutException'){ $net=$true }
    }
    if(-not $msgs.Count){ $msgs.Add($text) }
    $all=($msgs.ToArray() -join ' ')
    if($all -cmatch '\((401|403)\)|\b(Forbidden|Unauthorized)\b'){ return 'The server turned the request down. Try again later.' }
    if($all -cmatch '\(404\)|\bNot Found\b'){ return 'The server does not have it right now. Try again later.' }
    if($all -cmatch '\(429\)|Too Many Requests'){ return 'The server is busy right now. Try again in a few minutes.' }
    if($all -match '\(5\d\d\)'){ return 'The server has a problem right now. Try again later.' }
    if($net -or $all -match '(?i)remote name could not be resolved|unable to connect|timed? ?out|underlying connection was closed|no such host|could not establish|actively refused|network is unreachable|no connection could be made|error occurred while sending the request|task was canceled'){ return 'Couldn''t reach the internet. Check your connection and try again.' }
    # 5.28.8 (group 7, part 4): access denied in plain words with the fix; no Windows codes (0x80070005, NTSTATUS) on screen.
    if($denied -or $all -match '(?i)\baccess (is )?denied\b|0x80070005|0xC0000022'){ return 'Windows didn''t allow this without administrator rights. Restart YUMRAM as administrator and try again.' }
    $m=([string]$msgs[0] -replace '^Exception calling "[^"]+" with "\d+" argument\(s\): ','').Trim().Trim('"').Trim()
    $m=($m -replace '\s*\((?:[^()]*\b)?0x[0-9A-Fa-f]{6,8}\)','' -replace '\s*(?:HRESULT|NTSTATUS|error code|code)?:?\s*\b0x[0-9A-Fa-f]{6,8}\b','').Trim()
    if(-not $m){ return 'Something went wrong. Try again.' }
    return $m
}

function Update-YumThreatDb {
    # Downloads the newest YUMRAM threat database when it changed. Only yumram_*.yar / .hsb files and the manifest are
    # accepted, after the SHA-256 GitHub publishes for the download matches. Returns @{Success;Message;Changed}.
    # 5.27.6: installed into YUMRAM's own threat-db folder (YUMRAM's scanner).
    $dest=Get-YumThreatDbFolder
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r=$null; $a=$null; $sha=''; $ext=''
        try{ $r=Invoke-RestMethod -Uri $script:YumThreatDbApi -Headers @{'User-Agent'='YUMRAM-PC-care';'Accept'='application/vnd.github+json'} -TimeoutSec 30 }catch{ $r=$null }
        if($null -ne $r){
            $ext=Update-YumExtensionLists -Release $r   # 5.27.8: same release, its own small files
            $a=$r.assets | Where-Object { [string]$_.name -eq 'yumram-threat-db.zip' } | Select-Object -First 1
            if($null -eq $a){ return [pscustomobject]@{Success=$false;Changed=$false;Message='The YUMRAM threat database is not published yet.'} }
            if([string]$a.digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToLowerInvariant() }
        }else{
            # 5.28.3: GitHub's API allows 60 requests an hour per internet connection without an account and answers
            # "403 Forbidden" after that (seen on the user's PC: the database never installed). The release files
            # themselves have no such limit: the zip and the SHA-256 the daily build publishes next to it.
            $base=$script:YumThreatDbApi -replace '^https://api\.github\.com/repos/([^/]+/[^/]+)/releases/tags/(.+)$','https://github.com/$1/releases/download/$2'
            $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'
            try{ $sumText=$wc.DownloadString($base+'/yumram-threat-db.sha256') } finally { $wc.Dispose() }
            if([string]$sumText -match '(?m)^([0-9a-fA-F]{64})\s+\*?yumram-threat-db\.zip\s*$'){ $sha=$Matches[1].ToLowerInvariant() }
            $a=[pscustomobject]@{browser_download_url=($base+'/yumram-threat-db.zip')}
            $ext=Update-YumExtensionLists -Release (ConvertFrom-YumListChecksums -Text $sumText -Base $base)   # 5.29.3 (Q-108): this way too
        }
        $extNote=$(if($ext){' The list of harmful browser extensions was not updated: '+$ext}else{''})
        if(-not $sha){ return [pscustomobject]@{Success=$false;Changed=$false;Message='GitHub gave no SHA-256 for the threat database, so it was not installed.'} }
        $st=Get-YumClamAvState; $have=''; try{ if($st -and $st.PSObject.Properties['ThreatDbSha']){ $have=[string]$st.ThreatDbSha } }catch{}
        $info=Get-YumThreatDbInfo
        if($have -eq $sha -and $null -ne $info){ return [pscustomobject]@{Success=$true;Changed=$false;Message=('YUMRAM threat database is current ({0} rule files).' -f $info.RuleFiles)+$extNote} }
        $tmp=Join-Path $env:TEMP ('yum-tdb-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
        try{
            $zip=Join-Path $tmp 'db.zip'
            $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'; try{ $wc.DownloadFile([string]$a.browser_download_url,$zip) } finally { $wc.Dispose() }
            if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha){ throw 'The download does not match its published SHA-256 - not installed.' }
            # 5.28.4 (#11): the signature published next to it (none yet = the build key is not set up).
            $sigUrl=$(if($null -ne $r){ $sa=@($r.assets | Where-Object { [string]$_.name -eq 'yumram-threat-db.sig' } | Select-Object -First 1); if($sa.Count){ [string]$sa[0].browser_download_url }else{ '' } }else{ ([string]$a.browser_download_url) -replace 'yumram-threat-db\.zip$','yumram-threat-db.sig' })
            $sigText=''; if($sigUrl){ try{ $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'; try{ $sigText=$wc.DownloadString($sigUrl) } finally { $wc.Dispose() } }catch{ $sigText='' } }
            $pol=Test-YumThreatDbDownload -SigText $sigText -Sha $sha
            # Checked as a whole and swapped in all at once (Install-YumThreatDbZip); the database in use stays until then.
            [void](Install-YumThreatDbZip -Zip $zip)
        } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        Set-YumClamAvState -Values @{ThreatDbSha=$sha;ThreatDbChecked=(Get-Date).ToString('o')}
        if($pol.Signed){ Set-YumClamAvState -Values @{ThreatDbBuilt=$pol.Built.ToString('o')} }
        $info=Get-YumThreatDbInfo
        return [pscustomobject]@{Success=$true;Changed=$true;Message=('YUMRAM threat database {0}: {1} rule files{2}.' -f $info.Version,$info.RuleFiles,$(if([int]$info.Hashes){', {0:N0} malware hashes' -f [int]$info.Hashes}else{''}))+$extNote}
    }catch{ return [pscustomobject]@{Success=$false;Changed=$false;Message=('YUMRAM threat database not updated. {0}' -f (ConvertTo-YumPlainError $_))} }   # 5.28.6 (#38): plain words
}
function Get-YumCommandFile {
    # The program a command line starts: "C:\x\a.exe" -arg -> C:\x\a.exe. Script hosts and rundll32 give the script or DLL
    # they run instead (wscript x.vbs, powershell -File x.ps1, rundll32 x.dll,Entry), because that file is what does the work.
    param([string]$Command)
    if([string]::IsNullOrWhiteSpace($Command)){ return $null }
    $c=[Environment]::ExpandEnvironmentVariables($Command.Trim())
    if($c -like '\??\*'){ $c=$c.Substring(4) }
    if($c -match '^(?i)\\SystemRoot\\'){ $c=Join-Path $env:windir $c.Substring(12) }
    $m=[regex]::Match($c,'^\s*"([^"]+)"|^\s*(\S+?\.(exe|com|scr|bat|cmd|pif))(\s|$)','IgnoreCase')
    if(-not $m.Success){ $m=[regex]::Match($c,'^\s*(.+?\.(exe|com|scr|bat|cmd|pif))(\s|$)','IgnoreCase') }   # unquoted path with spaces
    if(-not $m.Success){ return $null }
    $exe=$(if($m.Groups[1].Success -and $m.Groups[1].Value){$m.Groups[1].Value}else{$m.Groups[2].Value})
    $rest=$c.Substring($m.Index+$m.Length)
    $leaf=[IO.Path]::GetFileName($exe).ToLowerInvariant()
    if($leaf -in 'wscript.exe','cscript.exe','mshta.exe','powershell.exe','pwsh.exe','cmd.exe','rundll32.exe','regsvr32.exe'){
        $s=[regex]::Match($rest,'"([^"]+\.(vbs|vbe|js|jse|wsf|hta|ps1|bat|cmd|dll|ocx|cpl))"|(\S+\.(vbs|vbe|js|jse|wsf|hta|ps1|bat|cmd|dll|ocx|cpl))\b','IgnoreCase')
        if($s.Success){ $p=$(if($s.Groups[1].Value){$s.Groups[1].Value}else{$s.Groups[3].Value}); if([IO.Path]::IsPathRooted($p)){ return $p } }
    }
    if(-not [IO.Path]::IsPathRooted($exe)){
        foreach($d in @((Join-Path $env:windir 'System32'),$env:windir)){ $f=Join-Path $d $exe; if([IO.File]::Exists($f)){ return $f } }
        return $null
    }
    return $exe
}

function Get-YumAutorunFiles {
    # 5.27.8: what a Quick scan checks besides the usual folders - the places malware uses to stay on a PC (as the big
    # scanners' "threat scan" does): Run / RunOnce keys, programs running right now, scheduled tasks and services.
    # Windows' own files (under the Windows folder) are skipped for speed; everything else is checked. Read-only.
    $set=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $win=([string]$env:windir).TrimEnd('\')+'\'
    $put={ param($p) if($p -and -not $p.StartsWith($win,[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($p)){ [void]$set.Add($p) } }
    foreach($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce','HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce'){
        try{ foreach($pr in @((Get-ItemProperty -LiteralPath $k -ErrorAction Stop).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' })){ & $put (Get-YumCommandFile ([string]$pr.Value)) } }catch{}
    }
    try{ foreach($pp in @([Diagnostics.Process]::GetProcesses())){ try{ & $put ([string][YumRamProcActivity]::ImagePath($pp.Id)) }catch{} finally{ $pp.Dispose() } } }catch{}
    try{
        $svc=New-Object -ComObject Schedule.Service; $svc.Connect()
        $folders=New-Object System.Collections.Generic.Queue[object]; $folders.Enqueue($svc.GetFolder('\'))
        while($folders.Count){
            $f=$folders.Dequeue()
            try{ foreach($sub in @($f.GetFolders(0))){ $folders.Enqueue($sub) } }catch{}
            try{ foreach($task in @($f.GetTasks(1))){ try{ foreach($a in @($task.Definition.Actions)){ if($a.Type -eq 0){ & $put (Get-YumCommandFile ('"{0}" {1}' -f $a.Path.Trim('"'),$a.Arguments)) } } }catch{} } }catch{}
        }
    }catch{}
    try{
        foreach($s in @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction Stop)){
            try{ $ip=[string]$s.GetValue('ImagePath'); $ty=[int]$s.GetValue('Type'); if($ip -and ($ty -band 0x30)){ & $put (Get-YumCommandFile $ip) } }catch{}   # 0x10/0x20: programs, not drivers
        }
    }catch{}
    return @($set)
}

function Get-YumClamScanTargets {
    # Quick = where downloads and malware usually land, plus every program that starts with Windows.
    # Full = every fixed drive. Folder = what you pick.
    param([ValidateSet('Quick','Full','Folder')][string]$Kind='Quick',[string]$Folder)
    $t=New-Object System.Collections.Generic.List[string]
    $add={ param($x) if($x -and ([IO.Directory]::Exists($x) -or [IO.File]::Exists($x)) -and -not $t.Contains($x)){ $t.Add($x) } }
    switch($Kind){
        'Folder' { & $add $Folder }
        'Full'   { foreach($d in [IO.DriveInfo]::GetDrives()){ try{ if($d.DriveType -eq 'Fixed' -and $d.IsReady){ & $add $d.RootDirectory.FullName } }catch{} } }
        default  {
            $u=$env:USERPROFILE
            foreach($x in @((Join-Path $u 'Downloads'),(Join-Path $u 'Desktop'),$env:TEMP,(Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'),(Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup'),(Join-Path $env:PUBLIC 'Downloads'),(Join-Path $env:PUBLIC 'Desktop'))){ & $add $x }
            # Programs that start with Windows, programs running now, scheduled tasks and services - the files themselves.
            foreach($x in @(Get-YumAutorunFiles)){ & $add $x }
        }
    }
    return $t.ToArray()   # unrolled: callers wrap it in @() (a nested array became one joined path - Quick and Full scans checked nothing)
}

function Get-YumRemovableDrives {
    # USB sticks and memory cards that are plugged in and readable. Key = letter + label + size (a different stick in
    # the same slot is a new drive).
    @([IO.DriveInfo]::GetDrives() | Where-Object { try{ $_.DriveType -eq 'Removable' -and $_.IsReady }catch{ $false } } | ForEach-Object {
        [pscustomobject]@{Root=$_.RootDirectory.FullName;Label=$(try{[string]$_.VolumeLabel}catch{''});SizeGB=$(try{[math]::Round($_.TotalSize/1GB,1)}catch{0});Key=('{0}|{1}|{2}' -f $_.Name,$(try{$_.VolumeLabel}catch{''}),$(try{$_.TotalSize}catch{0}))}
    })
}

function Get-YumUsbRiskyFiles {
    # 5.25.1 (security suites' "scan USB drives"): the files on a stick that can run or trick you into running them -
    # programs, scripts, shortcuts, autorun, Office files with macros, archives. Four folders deep, at most 3,000 files,
    # so a big photo or video stick is checked in seconds instead of an hour.
    param([Parameter(Mandatory=$true)][string]$Root,[int]$MaxFiles=3000,[int]$MaxDepth=4)
    $ext='^(?i)\.(exe|dll|scr|com|pif|msi|bat|cmd|ps1|vbs|vbe|js|jse|wsf|hta|lnk|jar|inf|reg|docm|xlsm|pptm|zip|rar|7z|iso)$'
    $out=New-Object System.Collections.Generic.List[string]
    $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue(@($Root,0))
    while($q.Count -and $out.Count -lt $MaxFiles){
        $it=$q.Dequeue(); $dir=[string]$it[0]; $depth=[int]$it[1]
        try{ foreach($f in [IO.Directory]::GetFiles($dir)){ if([IO.Path]::GetExtension($f) -match $ext -or [IO.Path]::GetFileName($f) -ieq 'autorun.inf'){ $out.Add($f); if($out.Count -ge $MaxFiles){ break } } } }catch{}
        if($depth -ge $MaxDepth){ continue }
        try{ foreach($d in [IO.Directory]::GetDirectories($dir)){ $n=[IO.Path]::GetFileName($d); if($n -in 'System Volume Information','$RECYCLE.BIN'){ continue }; try{ if(([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -ne 0){ continue } }catch{ continue }; $q.Enqueue(@($d,($depth+1))) } }catch{}
    }
    return $out.ToArray()   # (no leading comma: callers pipe it or wrap it in @())
}

# ------------------------------------------------------------------ quarantine
# 5.28.4 (GitHub #15): quarantine is a small journaled transaction. Every item in index.json has a State:
#   Prepared  - written BEFORE the file is touched;  Done - moved and verified;  Restoring / Deleting - written before
#   the payload is moved back or deleted. The index is written to a temp file, read back, and swapped in with a .bak copy
#   (never overwritten in place). If YUMRAM stops at any point, Repair-YumQuarantine settles every item on the next look:
#   a payload that arrived is kept (Done), one that never arrived is dropped (the file is still where it was), and a
#   payload file with no index entry is shown as "recovered" instead of disappearing. Moves go through
#   YumScan.FileVault (Core\ScanEngine.cs): the file is opened once, proven to be the scanned file (file ID + SHA-256),
#   and that open file is moved - so a file swapped in at the same path after the scan is never moved for the old find.
# Honest limit: the quarantine folder is in your user profile, so a program running as you could still change it; the
# hash recorded for every item is checked before anything is put back or deleted.
function Initialize-YumFileVault {
    if('YumScan.FileVault' -as [type]){ return }
    Add-YumCompiledType -TypeName 'YumScan.Engine' -Source ([IO.File]::ReadAllText((Get-YumScanEngineSource))) -ReferencedAssemblies @('System.IO.Compression')
}

# 5.29.3 (line 225): one at a time for everybody who writes the list. The file check, the ransomware guard and the page each have
# their own thread; two at once wrote over each other's list, and a look at the page took a file that was still being moved for a
# broken-off one. The file stayed in quarantine, but its name and place were gone.
$script:YumQuarantineBusy=$false   # the last look at the list could not wait for a move that was going on
$script:YumQuarantineBusyText='YUMRAM is still moving another file. Nothing was changed. Please try again in a moment.'

function Enter-YumQuarantineLock {
    # Waits so many seconds at most. Returns the lock, for Exit-YumQuarantineLock on the same thread, or $null.
    param([double]$Seconds=0)
    try{
        $sha=[Security.Cryptography.SHA256]::Create()
        try{ $id=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(([string](Get-YumClamAvPaths).Quarantine).ToLowerInvariant())),0,8).Replace('-','') }finally{ $sha.Dispose() }
        # The person's own account may use it, also when a YUMRAM with administrator rights made it.
        $rule=New-Object Security.AccessControl.MutexSecurity
        $rule.AddAccessRule((New-Object Security.AccessControl.MutexAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User,'FullControl','Allow')))
        $new=$false; $m=New-Object Threading.Mutex($false,('Local\YUMRAM-quarantine-'+$id),[ref]$new,$rule)
    }catch{ try{ Write-YumLog ('Quarantine: the lock could not be made ({0}).' -f $_.Exception.Message) }catch{}; return $null }
    $got=$false
    try{ $got=$m.WaitOne([int]($Seconds*1000)) }catch{ $e=$_.Exception; while($null -ne $e.InnerException){ $e=$e.InnerException }; $got=($e -is [Threading.AbandonedMutexException]) }   # whoever had it is gone: it is ours now
    if($got){ return $m }
    $m.Dispose(); return $null
}
function Exit-YumQuarantineLock { param($Lock) if($null -ne $Lock){ try{ $Lock.ReleaseMutex() }catch{}; $Lock.Dispose() } }

function Read-YumQuarantineIndexFile {
    # $null: no such file. A file that is empty or damaged throws. Reading never keeps somebody else from replacing the file.
    param([string]$File)
    if(-not [IO.File]::Exists($File)){ return $null }
    $fs=New-Object IO.FileStream($File,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete'))
    try{ $raw=(New-Object IO.StreamReader($fs)).ReadToEnd() }finally{ $fs.Dispose() }
    if([string]::IsNullOrWhiteSpace($raw)){ throw 'the file is empty' }
    $j=ConvertFrom-Json -InputObject $raw
    return ,@(@($j) | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Id'] -and ([string]$_.Id) -match '^[0-9a-f]{32}$' })
}

function Get-YumQuarantineIndex {
    # Every index entry (any state). A damaged index falls back to the .bak copy.
    $p=Get-YumClamAvPaths
    foreach($f in $p.QuarantineIndex,($p.QuarantineIndex+'.bak')){
        try{ $r=Read-YumQuarantineIndexFile -File $f; if($null -ne $r){ return @($r) } }catch{ try{ Write-YumLog ('Quarantine: {0} could not be read ({1}).' -f $f,$_.Exception.Message) }catch{} }
    }
    return @()
}

function Save-YumQuarantineIndex {
    param([object[]]$Items)
    $p=Get-YumClamAvPaths; $f=$p.QuarantineIndex; $tmp=$f+'.tmp'
    $json=ConvertTo-Json -InputObject @($Items) -Depth 3
    [IO.File]::WriteAllText($tmp,$json,(New-Object Text.UTF8Encoding $false))
    [void](Read-YumQuarantineIndexFile -File $tmp)   # throws if it did not land complete
    if([IO.File]::Exists($f)){ [IO.File]::Replace($tmp,$f,($f+'.bak')) } else { [IO.File]::Move($tmp,$f) }
}

function Get-YumQuarantineItemState { param($Item) if($Item.PSObject.Properties['State'] -and $Item.State){ return [string]$Item.State }; return 'Done' }

function Set-YumQuarantineItemState {
    param([object[]]$Items,[string]$Id,[string]$State)
    foreach($x in $Items){ if([string]$x.Id -eq $Id){ if($x.PSObject.Properties['State']){ $x.State=$State } else { $x | Add-Member -NotePropertyName State -NotePropertyValue $State } } }
}

function Find-YumQuarantinePlace {
    # 5.29.3 (line 225): where a file without its record was: first the copy of the list, then YUMRAM's log, by the exact SHA-256.
    # Only when the log names one single place. Returns an object with Original, Threat, Date and PlaceFrom ('list' or 'log'), or $null.
    param([string]$Id,[string]$Sha256)
    $p=Get-YumClamAvPaths
    try{ $list=Read-YumQuarantineIndexFile -File ($p.QuarantineIndex+'.bak'); foreach($x in $list){
        if($null -ne $x -and [string]$x.Id -eq $Id -and [string]$x.Original -and (-not [string]$x.Sha256 -or -not $Sha256 -or [string]$x.Sha256 -eq $Sha256)){ return [pscustomobject]@{Original=[string]$x.Original;Threat=[string]$x.Threat;Date=[string]$x.Date;PlaceFrom='list'} }
    } }catch{}
    if($Sha256 -notmatch '^[0-9A-Fa-f]{64}$'){ return $null }
    $log=Get-YumLogPath; if(-not $log){ return $null }
    $found=@{}; $last=$null
    foreach($f in [IO.Path]::ChangeExtension($log,'.old.log'),$log){
        if(-not [IO.File]::Exists($f)){ continue }
        try{
            $r=New-Object IO.StreamReader((New-Object IO.FileStream($f,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete'))))
            try{
                while($null -ne ($line=$r.ReadLine())){
                    if($line.IndexOf($Sha256,[StringComparison]::OrdinalIgnoreCase) -lt 0){ continue }
                    if($line -notmatch '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)[^\]]*\] Quarantine: moved ([A-Za-z]:\\.+), SHA-256 [0-9A-Fa-f]{64}\) to quarantine'){ continue }
                    $when=$Matches[1]; $text=$Matches[2]
                    # "path (why": a path can have " (" in it as well, so every way to read it counts.
                    $ways=@(for($k=$text.IndexOf(' (');$k -gt 0;$k=$text.IndexOf(' (',$k+1)){ [pscustomobject]@{Path=$text.Substring(0,$k);Why=$text.Substring($k+2)} })
                    if($ways.Count -gt 1){ $ways=@($ways | Where-Object { $_.Path -match '\.[A-Za-z0-9]{1,8}$' }) }
                    if($ways.Count -ne 1){ return $null }
                    $found[$ways[0].Path.ToLowerInvariant()]=$true; $last=[pscustomobject]@{Original=$ways[0].Path;Threat=$ways[0].Why;Date=([datetime]$when).ToString('o');PlaceFrom='log'}
                }
            }finally{ $r.Dispose() }
        }catch{ return $null }
    }
    if($found.Count -eq 1){ return $last }
    return $null
}

function Repair-YumQuarantine {
    # Settles interrupted quarantine / restore / delete steps and lists payloads that lost their index entry.
    # Only for a caller that has the lock (Enter-YumQuarantineLock): otherwise a move that is going on looks broken off.
    $p=Get-YumClamAvPaths; $items=@(Get-YumQuarantineIndex); $changed=$false
    $keep=New-Object System.Collections.Generic.List[object]
    foreach($x in $items){
        $payload=Join-Path $p.Quarantine ([string]$x.Id+'.quarantine'); $has=[IO.File]::Exists($payload)
        $st=Get-YumQuarantineItemState -Item $x
        if($st -eq 'Done'){ if($has){ $keep.Add($x) } else { $changed=$true; try{ Write-YumLog ('Quarantine: {0} is no longer in quarantine (its file is gone).' -f $x.Original) }catch{} }; continue }
        $changed=$true
        if($has){
            # Prepared: it arrived (YUMRAM stopped before writing "Done"). Restoring / Deleting: it never left. Either way it is in quarantine.
            Set-YumQuarantineItemState -Items @($x) -Id ([string]$x.Id) -State 'Done'; $keep.Add($x)
        }
        try{ [IO.File]::Delete($payload+'.partial') }catch{}
    }
    $known=@{}; foreach($x in $keep){ $known[[string]$x.Id]=$true }
    # A row an older version left without a place: looked for once.
    for($i=0;$i -lt $keep.Count;$i++){
        $x=$keep[$i]; if([string]$x.Original -or $x.PSObject.Properties['Searched']){ continue }
        $at=Find-YumQuarantinePlace -Id ([string]$x.Id) -Sha256 ([string]$x.Sha256); $changed=$true
        if($at){ $keep[$i]=[pscustomobject]@{Id=[string]$x.Id;Original=$at.Original;Threat=$at.Threat;Size=[long]$x.Size;Sha256=[string]$x.Sha256;Date=$at.Date;State='Done';PlaceFrom=$at.PlaceFrom} }
        else{ $x | Add-Member -NotePropertyName Searched -NotePropertyValue $true }
    }
    foreach($f in @([IO.Directory]::GetFiles($p.Quarantine,'*.quarantine'))){
        $id=[IO.Path]::GetFileNameWithoutExtension($f)
        if($id -notmatch '^[0-9a-f]{32}$' -or $known.ContainsKey($id)){ continue }
        $hash=''; try{ Initialize-YumFileVault; $hash=[string][YumScan.FileVault]::HashOf($f) }catch{}
        $size=[long](New-Object IO.FileInfo $f).Length; $at=Find-YumQuarantinePlace -Id $id -Sha256 $hash; $changed=$true
        if($at){ $keep.Add([pscustomobject]@{Id=$id;Original=$at.Original;Threat=$at.Threat;Size=$size;Sha256=$hash;Date=$at.Date;State='Done';PlaceFrom=$at.PlaceFrom}); try{ Write-YumLog ('Quarantine: the place of {0} was found again.' -f $id) }catch{} }
        else{ $keep.Add([pscustomobject]@{Id=$id;Original='';Threat='Recovered after an interrupted quarantine';Size=$size;Sha256=$hash;Date=(Get-Date).ToString('o');State='Done';Recovered=$true;Searched=$true}) }
    }
    if($changed){ try{ Save-YumQuarantineIndex -Items $keep.ToArray() }catch{ try{ Write-YumLog ('Quarantine: the list could not be saved ({0}).' -f $_.Exception.Message) }catch{} } }
    return $keep.ToArray()
}

function Get-YumQuarantine {
    # For looking only. While a file is being moved nothing is settled or saved: the list as it stands, without that file.
    $lock=Enter-YumQuarantineLock -Seconds 0.3; $script:YumQuarantineBusy=($null -eq $lock)
    try{
        if($null -ne $lock){ return @(Repair-YumQuarantine) }
        $p=Get-YumClamAvPaths; return @(Get-YumQuarantineIndex | Where-Object { [IO.File]::Exists((Join-Path $p.Quarantine ([string]$_.Id+'.quarantine'))) })
    }catch{ try{ Write-YumLog ('Quarantine: the list could not be read ({0}).' -f $_.Exception.Message) }catch{}; return @() }
    finally{ Exit-YumQuarantineLock $lock }
}

function Move-YumToQuarantine {
    # Moves the file into YUMRAM's quarantine with a harmless name. Restorable. With -Sha256 / -FileId (from the scan),
    # only that exact file is moved: if it changed or was replaced since the scan, nothing is moved.
    # -WaitSeconds: how long it waits for another move. A big file from another drive takes its time.
    param([Parameter(Mandatory=$true)][string]$Path,[string]$Threat='',[string]$Sha256='',[string]$FileId='',[double]$WaitSeconds=120)
    $lock=$null
    try{
        Initialize-YumFileVault
        # 5.28.4 (#15): a hidden data stream ("file.txt:name") is checked through its own handle.
        $there=$(if([YumScan.FileVault]::IsStreamPath($Path)){ $null -ne [YumScan.FileVault]::IdentityOf($Path) }else{ [IO.File]::Exists($Path) })
        if(-not $there){ return [pscustomobject]@{Success=$false;Message='The file is not there any more.'} }
        $lock=Enter-YumQuarantineLock -Seconds $WaitSeconds; if($null -eq $lock){ return [pscustomobject]@{Success=$false;Message=$script:YumQuarantineBusyText} }
        $p=Get-YumClamAvPaths
        $items=@(Repair-YumQuarantine)   # a list that can't be read stops the move: it is never saved without the others
        $id=[guid]::NewGuid().ToString('N'); $dest=Join-Path $p.Quarantine ($id+'.quarantine')
        $entry=[pscustomobject]@{Id=$id;Original=$Path;Threat=$Threat;Size=[long]0;Sha256=$Sha256;FileId=$FileId;Date=(Get-Date).ToString('o');State='Prepared'}
        Save-YumQuarantineIndex -Items (@($items)+@($entry))
        $r=[YumScan.FileVault]::MoveVerified($Path,$dest,$Sha256,$FileId)
        if(-not $r.Ok){
            Save-YumQuarantineIndex -Items $items
            return [pscustomobject]@{Success=$false;Message=[string]$r.Message;Changed=[bool]$r.Changed}
        }
        $entry.Sha256=[string]$r.Sha256; $entry.Size=[long]$r.Size; $entry.FileId=[string]$r.FileId; $entry.State='Done'
        [void](Protect-YumQuarantinePayload -Path $dest)
        try{ Save-YumQuarantineIndex -Items (@($items)+@($entry)) }catch{}   # if this fails, the next look settles it (Prepared + payload = Done)
        try{ Write-YumLog ('Quarantine: moved {0} ({1}, SHA-256 {2}) to quarantine{3}.' -f $Path,$Threat,$r.Sha256,$(if($r.Copied){' (copied from another drive, checked, original deleted)'}else{''})) }catch{}
        return [pscustomobject]@{Success=$true;Message='Moved to quarantine. You can put it back or delete it for good.';Id=$id}
    }catch [UnauthorizedAccessException]{
        return [pscustomobject]@{Success=$false;Message='Windows did not allow it (the file is in a protected folder or in use). Run YUMRAM as administrator, or close the program using it.'}
    }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }
    finally{ Exit-YumQuarantineLock $lock }
}

function Protect-YumQuarantinePayload {
    # 5.28.4 (#15): a quarantined file gets its own permissions - you (read and delete only: it cannot be run or changed),
    # SYSTEM and Administrators. Not inherited, so a program running as you cannot run it or quietly swap its content
    # without first changing the permissions (which YUMRAM's hash check on put back / delete would still catch).
    param([string]$Path)
    try{
        $acl=New-Object System.Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true,$false)
        $me=[System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $sys=New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-18'; $adm=New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($me,([System.Security.AccessControl.FileSystemRights]'ReadData, ReadAttributes, ReadExtendedAttributes, ReadPermissions, Delete, Synchronize'),'Allow')))
        foreach($s in $sys,$adm){ $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($s,'FullControl','Allow'))) }
        [IO.File]::SetAccessControl($Path,$acl)
        return $true
    }catch{ try{ Write-YumLog ('Quarantine: could not set permissions on {0}: {1}' -f $Path,$_.Exception.Message) }catch{}; return $false }
}

function Reset-YumRestoredPermissions {
    # A file put back takes the permissions of the folder it is back in (the quarantine-only ones are removed).
    param([string]$Path)
    try{
        $acl=[IO.File]::GetAccessControl($Path)
        foreach($rule in @($acl.GetAccessRules($true,$false,[System.Security.Principal.SecurityIdentifier]))){ [void]$acl.RemoveAccessRuleSpecific($rule) }
        $acl.SetAccessRuleProtection($false,$false)
        [IO.File]::SetAccessControl($Path,$acl)
    }catch{ try{ Write-YumLog ('Quarantine: could not reset permissions on {0}: {1}' -f $Path,$_.Exception.Message) }catch{} }
}

function Restore-YumFromQuarantine {
    param([Parameter(Mandatory=$true)][string]$Id)
    $lock=Enter-YumQuarantineLock -Seconds 1; if($null -eq $lock){ return [pscustomobject]@{Success=$false;Message=$script:YumQuarantineBusyText} }
    try{ return (Restore-YumFromQuarantineLocked -Id $Id) }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }finally{ Exit-YumQuarantineLock $lock }
}
function Restore-YumFromQuarantineLocked {
    param([Parameter(Mandatory=$true)][string]$Id)
    $p=Get-YumClamAvPaths; $items=@(Repair-YumQuarantine); $it=$items | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if($null -eq $it){ return [pscustomobject]@{Success=$false;Message='Not in quarantine.'} }
    if([string]::IsNullOrEmpty([string]$it.Original)){ return [pscustomobject]@{Success=$false;Message='Where this file came from is not known (it was recovered after an interrupted quarantine), so it cannot be put back. You can delete it for good.'} }
    try{
        Initialize-YumFileVault
        $dest=[string]$it.Original
        # 5.28.4 (#15): a hidden data stream comes back as a normal file next to its file ("report.docx.name.restored"),
        # never written back into the file.
        if([YumScan.FileVault]::IsStreamPath($dest)){ $k=$dest.LastIndexOf(':'); $sn=($dest.Substring($k+1) -replace '[\\/:*?"<>|]','_'); $dest=('{0}.{1}.restored' -f $dest.Substring(0,$k),$sn) }
        # Never overwrite: a file now at the old place stays, the restored one gets " (restored)" / " (restored 2)" ...
        $n=1
        while([IO.File]::Exists($dest) -or [IO.Directory]::Exists($dest)){ $dest=Join-Path (Split-Path ([string]$it.Original)) ('{0} (restored{1}){2}' -f [IO.Path]::GetFileNameWithoutExtension([string]$it.Original),$(if($n -gt 1){' '+$n}else{''}),[IO.Path]::GetExtension([string]$it.Original)); $n++ }
        [void][IO.Directory]::CreateDirectory((Split-Path $dest))
        Set-YumQuarantineItemState -Items $items -Id $Id -State 'Restoring'; Save-YumQuarantineIndex -Items $items
        $r=[YumScan.FileVault]::MoveVerified((Join-Path $p.Quarantine ($Id+'.quarantine')),$dest,[string]$it.Sha256,'')
        if(-not $r.Ok){ Set-YumQuarantineItemState -Items $items -Id $Id -State 'Done'; Save-YumQuarantineIndex -Items $items; return [pscustomobject]@{Success=$false;Message=[string]$r.Message} }
        Reset-YumRestoredPermissions -Path $dest
        try{ Save-YumQuarantineIndex -Items @($items | Where-Object { $_.Id -ne $Id }) }catch{}
        try{ Write-YumLog ('Quarantine: put back {0} (SHA-256 {1}).' -f $dest,$r.Sha256) }catch{}
        return [pscustomobject]@{Success=$true;Message=('Put back: {0}' -f $dest)}
    }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }
}

function Save-YumQuarantineCopy {
    # 5.29.3 (line 225): a copy of a file whose name and place are not known, without an ending. Never over a file that is there,
    # and only when what was written is what lies in quarantine, which stays as it is.
    param([Parameter(Mandatory=$true)][string]$Id,[Parameter(Mandatory=$true)][string]$Folder)
    $lock=Enter-YumQuarantineLock -Seconds 30; if($null -eq $lock){ return [pscustomobject]@{Success=$false;Message=$script:YumQuarantineBusyText} }
    $to=$null
    try{
        Initialize-YumFileVault; $p=Get-YumClamAvPaths; $it=@(Repair-YumQuarantine | Where-Object { [string]$_.Id -eq $Id })
        if($it.Count -ne 1){ throw 'it is not in quarantine any more' }
        $from=Join-Path $p.Quarantine ($Id+'.quarantine'); $want=$(if([string]$it[0].Sha256){ [string]$it[0].Sha256 }else{ [string][YumScan.FileVault]::HashOf($from) })
        $name=Get-YumQuarantineCopyName -Item $it[0]; $out=$null
        $in=New-Object IO.FileStream($from,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        try{
            for($n=1;$null -eq $out;$n++){
                $path=Join-Path $Folder $(if($n -gt 1){ '{0} ({1})' -f $name,$n }else{ $name })
                if($n -lt 1000 -and ([IO.File]::Exists($path) -or [IO.Directory]::Exists($path))){ continue }
                $out=New-Object IO.FileStream($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None); $to=$path
            }
            try{ $in.CopyTo($out) }finally{ $out.Dispose() }
        }finally{ $in.Dispose() }
        if([string][YumScan.FileVault]::HashOf($to) -ne $want){ throw 'the copy is not the same as the file in quarantine' }
        try{ Write-YumLog ('Quarantine: a copy was saved as {0} (SHA-256 {1}).' -f $to,$want) }catch{}
        return [pscustomobject]@{Success=$true;Message=('Saved as {0}. It''s still in quarantine too.' -f $to);Path=$to}
    }catch{
        $e=$_.Exception; while($null -ne $e.InnerException){ $e=$e.InnerException }
        if($to){ try{ [IO.File]::Delete($to) }catch{} }
        return [pscustomobject]@{Success=$false;Message=('Not saved: {0}. The file is still in quarantine.' -f ([string]$e.Message).Trim().TrimEnd('.'))}
    }finally{ Exit-YumQuarantineLock $lock }
}
function Get-YumQuarantineCopyName { param($Item) return ('file from quarantine '+([string]$Item.Id).Substring(0,8)) }

function Remove-YumQuarantineItem {
    param([Parameter(Mandatory=$true)][string]$Id)
    $lock=Enter-YumQuarantineLock -Seconds 1; if($null -eq $lock){ return [pscustomobject]@{Success=$false;Message=$script:YumQuarantineBusyText} }
    try{ return (Remove-YumQuarantineItemLocked -Id $Id) }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }finally{ Exit-YumQuarantineLock $lock }
}
function Remove-YumQuarantineItemLocked {
    param([Parameter(Mandatory=$true)][string]$Id)
    $p=Get-YumClamAvPaths; $items=@(Repair-YumQuarantine); $it=$items | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if($null -eq $it){ return [pscustomobject]@{Success=$false;Message='Not in quarantine.'} }
    try{
        Initialize-YumFileVault
        Set-YumQuarantineItemState -Items $items -Id $Id -State 'Deleting'; Save-YumQuarantineIndex -Items $items
        $r=[YumScan.FileVault]::DeleteVerified((Join-Path $p.Quarantine ($Id+'.quarantine')),[string]$it.Sha256)
        if(-not $r.Ok){ Set-YumQuarantineItemState -Items $items -Id $Id -State 'Done'; Save-YumQuarantineIndex -Items $items; return [pscustomobject]@{Success=$false;Message=[string]$r.Message} }
        try{ Save-YumQuarantineIndex -Items @($items | Where-Object { $_.Id -ne $Id }) }catch{}
        return [pscustomobject]@{Success=$true;Message='Deleted for good.'}
    }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }
}

