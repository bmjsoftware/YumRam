#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.10: updates from GitHub Releases.
#
# Check:   GET https://api.github.com/repos/<UpdateRepository>/releases/latest about every 15 minutes (opt-out
#          in Settings). Only a generic User-Agent is sent; nothing about you or your PC.
# Verify:  the release must contain YUMRAM-<version>.zip and its SHA-256 (GitHub's own asset "digest",
#          or a SHA256SUMS.txt asset), AND (5.27.7) a manifest signed with BMJ Software's own update key that names
#          this version and the same SHA-256 (Signatures\ in the repository, fetched from raw.githubusercontent.com).
#          No hash or no valid signature = no install. The unpacked VERSION must match the tag.
# Install: download to %TEMP%, verify, unpack to a staging folder, then the new YUMRAM.exe applies it
#          after this YUMRAM closes: backs up program files to .previous, copies the update in (your
#          config, statistics, learned data and logs are never touched) and starts YUMRAM again.
#          Undo: YUMRAM.exe --rollback.

function ConvertTo-YumVersion {
    param([string]$Text)
    $t=([string]$Text).Trim() -replace '^[vV]',''
    $m=[regex]::Match($t,'^\d+(\.\d+){1,3}')
    if(-not $m.Success){return $null}
    try{ return [version]$m.Value }catch{ return $null }
}

# 5.29.0 (CEO, 2026-12-14): test builds carry a pre-release version below the release they lead to - 5.28.9-r11 comes
# before 5.28.9 - so the published release replaces them. The owner ran an r11 test build labelled 5.28.9, and the
# updater saw the published 5.28.9 as the same version and never installed it.
function Get-YumVersionParts {
    # @{Number=[version];Pre='r11' or ''} for "5.28.9", "v5.28.9" or "5.28.9-r11"; $null for anything else.
    param([string]$Text)
    $m=[regex]::Match((([string]$Text).Trim() -replace '^[vV]',''),'^(\d+(?:\.\d+){1,3})(?:-(r\d{1,4}))?$')
    if(-not $m.Success){ return $null }
    try{ return [pscustomobject]@{Number=[version]$m.Groups[1].Value;Pre=[string]$m.Groups[2].Value} }catch{ return $null }
}
function Compare-YumVersion {
    # -1, 0 or 1 like CompareTo; $null when either is not a version. A release ranks above every pre-release of the
    # same number (5.28.9 > 5.28.9-r11 > 5.28.9-r9 > 5.28.8).
    param([string]$A,[string]$B)
    $x=Get-YumVersionParts $A; $y=Get-YumVersionParts $B
    if($null -eq $x -or $null -eq $y){ return $null }
    $c=$x.Number.CompareTo($y.Number); if($c -ne 0){ return [Math]::Sign($c) }
    if($x.Pre -eq $y.Pre){ return 0 }
    if(-not $x.Pre){ return 1 }
    if(-not $y.Pre){ return -1 }
    return [Math]::Sign(([int]$x.Pre.Substring(1)).CompareTo([int]$y.Pre.Substring(1)))
}
# 5.25.0: the project moved from github.com/bigmanjer/YumRam to github.com/bmjsoftware/YumRam. GitHub redirects the old
# address, so older copies keep finding updates - but only as long as nobody creates a new "bigmanjer/YumRam". This
# version asks the new home first and the old one as a fallback, and moves a saved old name to the new one.
$script:YumHomeRepository='bmjsoftware/YumRam'
$script:YumFormerRepositories=@('bigmanjer/YumRam')

function Get-YumUpdateRepository {
    $repo=$script:YumHomeRepository
    try{ $r=[string]$script:Yum.Config['UpdateRepository']; if($r -and $r -match '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'){ $repo=$r } }catch{}
    if(@($script:YumFormerRepositories | Where-Object { $_ -ieq $repo }).Count){ $repo=$script:YumHomeRepository }
    return $repo
}

function Update-YumRepositoryMove {
    # A config that still names the old home is moved to the new one (once, quietly).
    try{
        $r=[string]$script:Yum.Config['UpdateRepository']
        if($r -and @($script:YumFormerRepositories | Where-Object { $_ -ieq $r }).Count){ Update-YumConfigValue -Name UpdateRepository -Value $script:YumHomeRepository; try{ Write-YumLog ('Update source moved: {0} -> {1}.' -f $r,$script:YumHomeRepository) }catch{} }
        $f=[string]$script:Yum.Config['CommunityFeedUrl']
        foreach($old in $script:YumFormerRepositories){ if($f -and $f -like ('*github*.com/{0}/*' -f $old)){ Update-YumConfigValue -Name CommunityFeedUrl -Value ($f.Replace($old,$script:YumHomeRepository)) } }
    }catch{}
}

function Get-YumUpdateFeedUrls {
    # Where to ask, in order: an explicit feed (tests / mirrors) only; else the home repository, then former homes.
    $c=$script:Yum.Config
    $override='';try{$override=[string]$c['UpdateFeedUrl']}catch{}
    if(-not [string]::IsNullOrWhiteSpace($override)){return @($override)}
    $repos=@(@(Get-YumUpdateRepository)+@($script:YumHomeRepository)+@($script:YumFormerRepositories) | Select-Object -Unique)
    return @($repos | ForEach-Object { 'https://api.github.com/repos/{0}/releases/latest' -f $_ })
}

function Get-YumUpdateFeedUrl { return (@(Get-YumUpdateFeedUrls) | Select-Object -First 1) }

function Test-YumUpdateUrlAllowed {
    # 5.28.8 (QA safety item): the updater fetches only https:// addresses. A file: address is allowed only when this PC's
    # own settings point the updater at a local test feed or mirror (UpdateFeedUrl / UpdateSignatureBaseUrl) - a release
    # answer (for example from the former home, if someone else ever took that name) can never send it to a local file.
    param([string]$Url)
    if($Url -match '^https://'){ return $true }
    if($Url -match '^file:'){
        $c=$null; try{ $c=$script:Yum.Config }catch{}
        foreach($k in 'UpdateFeedUrl','UpdateSignatureBaseUrl'){ $v=''; try{ $v=[string]$c[$k] }catch{}; if($v -match '^file:'){ return $true } }
    }
    return $false
}

function Invoke-YumUpdateRequest {
    param([string]$Url,[string]$OutFile)
    if(-not (Test-YumUpdateUrlAllowed -Url $Url)){ throw 'YUMRAM fetches updates only over HTTPS - an address in the release answer was refused.' }
    if($Url -match '^file:'){ $path=([uri]$Url).LocalPath; if($OutFile){Copy-Item -LiteralPath $path -Destination $OutFile -Force;return $null}; return [IO.File]::ReadAllText($path) }
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $wc=New-Object System.Net.WebClient
    $wc.Headers['User-Agent']='YUMRAM-Updater'
    $wc.Headers['Accept']='application/vnd.github+json'
    try{ if($OutFile){$wc.DownloadFile($Url,$OutFile);return $null}; return $wc.DownloadString($Url) } finally { $wc.Dispose() }
}

# --- 5.27.7 (issue #9): signed update manifests ---------------------------------------------------------------------
# GitHub's SHA-256 "digest" and SHA256SUMS.txt live beside the zip, so whoever could replace the zip could replace them
# too. Each release therefore also gets a manifest (version, file names, SHA-256) signed with BMJ Software's own update
# key - an ECDSA P-256 key kept off GitHub, on the maintainer's PC (Tools\Sign-UpdateManifest.ps1). The manifest and its
# signature are committed to the repository (Signatures\YUMRAM-<version>.manifest + .sig) and fetched from
# raw.githubusercontent.com. YUMRAM installs an update only when the signature checks out against a key built into
# this file, the manifest names exactly this version, and the downloaded zip has the signed SHA-256. Anything else -
# no signature yet, a broken or foreign signature, another version, another hash - and nothing is installed.
# Two keys are trusted: the everyday key and a backup kept offline, so losing one never strands users.
$script:YumUpdateSigningKeys=@(
    # Tools\New-UpdateSigningKey.ps1 (2026-12-06). Never remove one: installed copies trust exactly these (the only exception: retiring a key that was exposed - SECURITY.md, "Update signing keys").
    'RUNTMSAAAACe0LpB+cszfVmALJgsn7HPgls35zoh/pRnESnIF94lz5pSW83O/j5v90yL+eHMpETOpCp62u71BKQwCvl5HM0W',   # everyday key (maintainer's PC)
    'RUNTMSAAAABDwvwupbcZkumJUgUXpLC19qTttgtKi/77EyEkqvaO3tAUVWQhBb1SBkNK/GRNOcZdTeKia7CouIGsNjbTXKrN'   # backup key (kept offline)
)
$script:YumUpdateManifestHeader='YUMRAM update manifest v1'

function Get-YumUpdateManifestUrls {
    param([string]$Version)
    $c=$null; try{ $c=$script:Yum.Config }catch{}
    $override=''; try{ $override=[string]$c['UpdateSignatureBaseUrl'] }catch{}
    $base= if($override){ $override.TrimEnd('/') } else { 'https://raw.githubusercontent.com/{0}/main/Signatures' -f $script:YumHomeRepository }
    $n='YUMRAM-{0}.manifest' -f $Version
    return [pscustomobject]@{ Manifest=($base+'/'+$n); Signature=($base+'/'+$n+'.sig') }
}

function ConvertFrom-YumUpdateManifest {
    # Strict reader: the header line, one "version:" line, then "file:"/"sha256:" pairs. Anything else is refused.
    param([string]$Text)
    $lines=@(([string]$Text) -split "`r?`n" | Where-Object { $_ -ne '' })
    if($lines.Count -lt 4 -or $lines[0] -ne $script:YumUpdateManifestHeader){ throw 'The update manifest is not in the expected form.' }
    if($lines[1] -notmatch '^version: (\d+\.\d+\.\d+)$'){ throw 'The update manifest has no valid version line.' }
    $m=[ordered]@{ Version=$Matches[1]; Files=[ordered]@{} }
    $rest=@($lines[2..($lines.Count-1)])
    if($rest.Count % 2){ throw 'The update manifest has an unpaired file line.' }
    for($i=0;$i -lt $rest.Count;$i+=2){
        if($rest[$i] -notmatch '^file: ([A-Za-z0-9._-]+)$'){ throw 'The update manifest has an invalid file line.' }; $name=$Matches[1]
        if($rest[$i+1] -notmatch '^sha256: ([0-9a-f]{64})$'){ throw 'The update manifest has an invalid SHA-256 line.' }
        if($m.Files.Contains($name)){ throw 'The update manifest names a file twice.' }
        $m.Files[$name]=$Matches[1].ToUpperInvariant()
    }
    return [pscustomobject]$m
}

function ConvertTo-YumCanonicalManifest {
    # The exact text that is signed: non-empty lines joined by LF, one final LF - so git's line-ending conversion or a
    # trailing newline can never change what the signature covers.
    param([string]$Text)
    return ((@(([string]$Text) -split "`r?`n" | Where-Object { $_ -ne '' }) -join "`n") + "`n")
}

function Test-YumUpdateSignature {
    # $true when $Signature (base64, IEEE P1363 r||s) is a valid ECDSA P-256/SHA-256 signature of the manifest's exact
    # bytes (UTF-8) by one of $Keys.
    param([string]$ManifestText,[string]$Signature,[string[]]$Keys=@(Get-YumTrustedUpdateKeys))
    if([string]::IsNullOrWhiteSpace($Signature) -or -not @($Keys).Count){ return $false }
    $sig=$null; try{ $sig=[Convert]::FromBase64String($Signature.Trim()) }catch{ return $false }
    if($sig.Length -ne 64){ return $false }
    $data=[Text.Encoding]::UTF8.GetBytes((ConvertTo-YumCanonicalManifest -Text $ManifestText))
    foreach($k in @($Keys)){
        $key=$null; $ec=$null
        try{
            $key=[Security.Cryptography.CngKey]::Import([Convert]::FromBase64String($k),[Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
            if($key.Algorithm.Algorithm -ne 'ECDSA_P256'){ continue }
            $ec=New-Object Security.Cryptography.ECDsaCng($key); $ec.HashAlgorithm=[Security.Cryptography.CngAlgorithm]::Sha256
            if($ec.VerifyData($data,$sig)){ return $true }
        }catch{}finally{ if($ec){$ec.Dispose()}; if($key){$key.Dispose()} }
    }
    return $false
}

function Confirm-YumUpdateManifest {
    # Checks the signed manifest for a release; returns the SHA-256 it signs for $ZipName. Throws a plain-words reason
    # otherwise. -ManifestText/-Signature are for tests; normally both are downloaded.
    param([string]$Version,[string]$ZipName,[string]$ManifestText,[string]$Signature,[string[]]$Keys=@(Get-YumTrustedUpdateKeys))
    if(-not $PSBoundParameters.ContainsKey('ManifestText')){
        $u=Get-YumUpdateManifestUrls -Version $Version
        try{ $ManifestText=Invoke-YumUpdateRequest -Url $u.Manifest; $Signature=Invoke-YumUpdateRequest -Url $u.Signature }
        catch{ throw ('Version {0} is not signed yet - YUMRAM will try again later.' -f $Version) }
    }
    if(-not (Test-YumUpdateSignature -ManifestText $ManifestText -Signature $Signature -Keys $Keys)){ throw ('The signature of version {0} does not check out, so it was not installed.' -f $Version) }
    $m=ConvertFrom-YumUpdateManifest -Text $ManifestText
    if($m.Version -ne $Version){ throw ('The signed manifest is for version {0}, not {1}. Nothing was installed.' -f $m.Version,$Version) }
    if(-not $m.Files.Contains($ZipName)){ throw ('The signed manifest does not list {0}. Nothing was installed.' -f $ZipName) }
    return [string]$m.Files[$ZipName]
}

function Get-YumTrustedUpdateKeys {
    # The built-in keys, plus a key a test put into the running YUMRAM's memory ($script:Yum, never config.json).
    $k=@($script:YumUpdateSigningKeys)
    try{ $t=$script:Yum['TestUpdateSigningKeys']; if($t){ $k+=@($t) } }catch{}
    return @($k | Where-Object { $_ })
}

function Get-YumUpdateInfo {
    # Returns @{Status='UpToDate'|'Available'|'NoRelease'|'Error'; Current; Latest; Notes; ZipUrl; Sha256; PageUrl; Message}
    $currentText=([string]$script:Yum.Config.Version).Trim()
    $current=ConvertTo-YumVersion $currentText
    $shown=$(if(Get-YumVersionParts $currentText){ $currentText }else{ [string]$current })   # 5.29.0: a test build shows its -rN
    $info=[ordered]@{Status='Error';Current=$shown;Latest='';Notes='';ZipUrl='';ZipName='';Sha256='';PageUrl='';Message='';CheckedAt=(Get-Date)}
    try{
        # 5.25.0: the first address that answers wins; a 404 or network error moves on to the next one.
        $json=$null; $errs=@(); $all404=$true
        foreach($u in @(Get-YumUpdateFeedUrls)){
            try{ $json=Invoke-YumUpdateRequest -Url $u; if($json){ break } }
            catch{
                # 5.28.8 (QA safety item): only "not found" moves on to the next (former) home. Offline, a rate limit or a
                # server error stops here - a temporary problem never sends YUMRAM to an address someone else could own.
                $m=$_.Exception.Message; $errs+=$m; $ie=$_.Exception.InnerException
                $nf=($m -match '\b404\b') -or ($_.Exception -is [IO.FileNotFoundException]) -or ($ie -is [IO.FileNotFoundException])
                if(-not $nf){ $all404=$false; break }
            }
        }
        if(-not $json){ if($all404){ throw '404 - no release' }; throw ($errs | Select-Object -Last 1) }
        $rel=$json | ConvertFrom-Json
        $latest=ConvertTo-YumVersion ([string]$rel.tag_name)
        if($null -eq $latest){ try{ Write-YumLog ('Update check: the latest release tag "{0}" is not a version number.' -f $rel.tag_name) }catch{}; $info.Message='YUMRAM couldn''t read the newest version number on GitHub, so nothing was installed. YUMRAM tries again later.';return [pscustomobject]$info}
        $info.Latest=[string]$latest;$info.Notes=[string]$rel.body;$info.PageUrl=[string]$rel.html_url
        $zip=$null;$sums=$null
        foreach($a in @($rel.assets)){
            $n=[string]$a.name
            if($n -match '(?i)^YUMRAM.*\.zip$'){$zip=$a}
            elseif($n -match '(?i)^SHA256SUMS(\.txt)?$'){$sums=$a}
        }
        if($null -ne $zip){
            $info.ZipUrl=[string]$zip.browser_download_url;$info.ZipName=[string]$zip.name
            # GitHub publishes a "digest" (sha256:...) for every release asset.
            try{ if($zip.PSObject.Properties['digest'] -and [string]$zip.digest -match '^sha256:([0-9a-fA-F]{64})$'){$info.Sha256=$Matches[1].ToUpperInvariant()} }catch{}
            if(-not $info.Sha256 -and $null -ne $sums){
                try{
                    $txt=Invoke-YumUpdateRequest -Url ([string]$sums.browser_download_url)
                    foreach($line in ($txt -split "`r?`n")){ if($line -match ('^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($info.ZipName) + '\s*$')){$info.Sha256=$Matches[1].ToUpperInvariant()} }
                }catch{}
            }
        }
        $cmp=Compare-YumVersion -A ([string]$latest) -B $currentText   # 5.29.0: 5.28.9 is newer than the test build 5.28.9-r11
        if($null -ne $cmp -and $cmp -le 0){$info.Status='UpToDate';$info.Message=('You have the latest version ({0}).' -f $shown)}
        elseif(-not $info.ZipUrl){$info.Status='Error';$info.Message=('Version {0} is out, but it has no YUMRAM zip to install. Download it from the release page.' -f $latest)}
        elseif(-not $info.Sha256){$info.Status='Error';$info.Message=('Version {0} is out, but YUMRAM can''t check it is genuine yet, so it won''t install it by itself. YUMRAM tries again later.' -f $latest)}
        else{$info.Status='Available';$info.Message=('Version {0} is available (you have {1}).' -f $latest,$shown)}   # 5.29.0 (QA): the test build's -rN, as in the line above
    }catch{
        $msg=$_.Exception.Message
        if($msg -match '404'){$info.Status='NoRelease';$info.Message='No YUMRAM release has been published on GitHub yet.'}
        else{ try{ Write-YumLog ('Update check: GitHub did not answer: {0}' -f $msg) }catch{}; $info.Message='YUMRAM couldn''t reach GitHub to check for updates. Check your internet connection - YUMRAM tries again later.'}   # 5.28.9 (TODO 174): the exact error goes to the log
    }
    return [pscustomobject]$info
}

function Test-YumUpdateCheckDue {
    try{ if(-not [bool]$script:Yum.Config['UpdateCheckEnabled']){return $false} }catch{return $false}
    $last=[datetime]::MinValue;try{$last=[datetime]::Parse([string]$script:Yum.Config['UpdateLastCheck'],[Globalization.CultureInfo]::InvariantCulture)}catch{}
    # 5.15.6 (user: "update as soon as it's available, just not while gaming"): every 15 minutes. GitHub allows ~60
    # unauthenticated checks per hour from one address, so 4 per hour is well inside it. The UI timer asks every 5 min.
    return (((Get-Date)-$last).TotalMinutes -ge 15)
}

function New-YumUpdateFileList {
    # 5.28.4 (GitHub #9 / #17): the SHA-256 of every file, read from the verified download itself (not from the unpacked
    # folder), and compared with what was unpacked - a file changed or added in between stops the update. The list goes
    # to <work>\files.sha256 ("HASH relative\path" per line); its own SHA-256 is kept in memory and handed to the new
    # YUMRAM.exe, which checks every file again right before and right after installing.
    param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Staging,[Parameter(Mandatory=$true)][string]$Out)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $root=[IO.Path]::GetFullPath($Staging).TrimEnd('\'); $map=[ordered]@{}
    $za=[IO.Compression.ZipFile]::OpenRead($Zip)
    try{
        $names=@($za.Entries | Where-Object { -not $_.FullName.EndsWith('/') } | ForEach-Object { $_.FullName.Replace('/','\') })
        $prefix=''
        if(-not ($names -contains 'App\YUMRAM.ps1')){ $top=@($names | ForEach-Object { ($_ -split '\\')[0] } | Select-Object -Unique); if($top.Count -eq 1){ $prefix=$top[0]+'\' } }
        $sha=[Security.Cryptography.SHA256]::Create()
        try{
            foreach($e in @($za.Entries)){
                if($e.FullName.EndsWith('/')){ continue }
                $rel=$e.FullName.Replace('/','\'); if($prefix){ if(-not $rel.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){ throw ('Unexpected file in the package: {0}' -f $rel) }; $rel=$rel.Substring($prefix.Length) }
                $s=$e.Open(); try{ $h=[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-','') } finally { $s.Dispose() }
                $map[$rel]=$h
            }
        } finally { $sha.Dispose() }
    } finally { $za.Dispose() }
    $onDisk=@(Get-ChildItem -LiteralPath $root -Recurse -File -Force)
    if($onDisk.Count -ne $map.Count){ throw ('The unpacked update has {0} files, the package {1}. Nothing was installed.' -f $onDisk.Count,$map.Count) }
    foreach($k in $map.Keys){
        $f=Join-Path $root $k
        if(-not [IO.File]::Exists($f) -or (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -ne $map[$k]){ throw ('{0} changed after it was unpacked. Nothing was installed.' -f $k) }
    }
    $text=(@($map.Keys | ForEach-Object { '{0} {1}' -f $map[$_],$_ }) -join "`n")+"`n"
    $bytes=(New-Object Text.UTF8Encoding $false).GetBytes($text)
    [IO.File]::WriteAllBytes($Out,$bytes)
    $s2=[Security.Cryptography.SHA256]::Create(); try{ $listSha=[BitConverter]::ToString($s2.ComputeHash($bytes)).Replace('-','') } finally { $s2.Dispose() }
    return [pscustomobject]@{Path=$Out;Sha256=$listSha;Files=$map.Count;Exe=[string]$map['YUMRAM.exe']}
}

function Invoke-YumApplyStagedUpdate {
    # Hands a downloaded, verified update to the new YUMRAM.exe, which waits for this process to exit, swaps the
    # files (keeping settings and data) and starts YUMRAM again.
    param([Parameter(Mandatory=$true)][string]$Staging,[switch]$NoRestart,[string]$FileList='',[string]$FileListSha256='',[string]$ExeSha256='',[int]$WaitMs=5000)
    $exe=Join-Path $Staging 'YUMRAM.exe'
    if(-not (Test-Path -LiteralPath $exe)){throw 'The staged update has no YUMRAM.exe.'}
    if(Test-YumSourceCheckout){throw 'This YUMRAM runs from a source (git) folder - update it with git; the updater never overwrites it.'}
    $argList=@('--apply-update',('"{0}"' -f $Staging),'--target',('"{0}"' -f (Get-YumInstallRoot)),'--wait-pid',[string]$PID)
    if($NoRestart){$argList+='--no-restart'}
    # 5.28.4 (GitHub #16): in the no-prompt admin-only copy, the checked package (downloaded into the copy's own
    # admin-only Temp) refreshes the copy first; the user's folder is updated next, and the admin-only copy - not the
    # user's folder - is what starts again as administrator.
    if((Get-Command Test-YumRunningProtected -ErrorAction SilentlyContinue) -and (Test-YumRunningProtected)){
        [void](Install-YumProtectedCopy -Source $Staging)
        $argList+=@('--restart-root',('"{0}"' -f [string]$script:Yum.Root))
    }
    # 5.28.4 (#9): the new YUMRAM.exe re-checks every file against the list made from the verified download. The exe
    # itself is checked here and held open (others may read it, nobody may change or replace it) until it has started.
    $hold=$null
    if($FileList -and $FileListSha256 -match '^[0-9A-Fa-f]{64}$'){
        $argList+=@('--files',('"{0}"' -f $FileList),'--files-sha256',$FileListSha256)
        if($ExeSha256){
            $hold=New-Object IO.FileStream($exe,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            $s=[Security.Cryptography.SHA256]::Create(); try{ $h=[BitConverter]::ToString($s.ComputeHash($hold)).Replace('-','') } finally { $s.Dispose() }
            if($h -ne $ExeSha256.ToUpperInvariant()){ $hold.Dispose(); throw 'The new YUMRAM.exe changed after it was checked. Nothing was installed.' }
        }
    }
    # 5.28.6 (GitHub #39): antivirus can stop the new, not yet known updater the moment it starts from Temp (Windows then
    # says "could not be started"). YUMRAM used to close anyway and the user was left with no YUMRAM and no update. Now
    # this waits (at most -WaitMs) until the updater says it runs its own code (a one-time signal) or is still running;
    # if it stopped early, YUMRAM stays open and says so, and that version counts as failed (no retry loop).
    $sigName='Local\YUMRAM-V5-UpdaterStarted-'+[guid]::NewGuid().ToString('N'); $started=$null
    try{ $started=New-Object System.Threading.EventWaitHandle($false,[System.Threading.EventResetMode]::ManualReset,$sigName); $argList+=@('--started-signal',$sigName) }catch{ $started=$null }
    $proc=$null; $problem=''
    try{ $proc=Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $Staging -PassThru }
    catch{ $problem=Get-YumUpdaterStartProblem -HasExited $true -ExitCode $(if([int]$_.Exception.HResult -ne 0){ [int]$_.Exception.HResult }else{ 1 }) -Refused }
    finally{ if($hold){ $hold.Dispose() } }
    try{
        if($proc -and -not $problem){
            $sw=[Diagnostics.Stopwatch]::StartNew()
            while($sw.ElapsedMilliseconds -lt $WaitMs){
                if($proc.HasExited){ break }
                if($started){ if($started.WaitOne(100)){ break } } else { Start-Sleep -Milliseconds 100 }
            }
            $exited=$false; $code=0; try{ $exited=$proc.HasExited; if($exited){ $code=[int]$proc.ExitCode } }catch{}
            $problem=Get-YumUpdaterStartProblem -HasExited $exited -ExitCode $code
        }
    } finally { if($started){ $started.Dispose() } }
    if($problem){ Register-YumUpdaterFailure -Staging $Staging -Message $problem; throw $problem }
}

function ConvertTo-YumUpdateFailText {
    # 5.28.9 (TODO 174): what a failed update says on screen. YUMRAM's own plain sentences pass; manifests, hashes, file
    # lists, error codes and .NET errors become one calm sentence (the exact reason is in the log). Pure (tested).
    param([string]$Message)
    $m=([string]$Message).Trim()
    if($m -match '^(Version \S+ is not signed yet|The signature of version \S+ does not check out|The update download was damaged|Windows security stopped the YUMRAM updater|The YUMRAM updater stopped before|This YUMRAM runs from a source|Could not make a work folder)'){ return $m }
    if($m -match '(?i)remote name|unable to connect|could not be resolved|timed out|time-?out|connection|\(\d{3}\)|SSL|TLS'){ return 'YUMRAM couldn''t download the update. Nothing was changed - check your internet connection and try again.' }
    return 'The update didn''t install. Nothing was changed - YUMRAM is still the old version and keeps working.'
}

function Get-YumUpdaterStartProblem {
    # 5.28.6 (GitHub #39): '' when the updater is running; otherwise what to tell the user. Any early stop counts;
    # -2146232576 (0x80131700) is Windows' "this application could not be started" (the file was taken away at start).
    param([bool]$HasExited,[int]$ExitCode=0,[switch]$Refused)
    if(-not $HasExited){ return '' }
    if($Refused -or $ExitCode -eq -2146232576){ return 'Windows security stopped the YUMRAM updater before it could start. YUMRAM is still the old version and keeps working. You can update from the website.' }
    try{ Write-YumLog ('Updater stopped early with exit code {0}.' -f $ExitCode) }catch{}   # 5.28.9 (TODO 174): the code goes to the log, not on screen
    return 'The YUMRAM updater stopped before it could install the update. YUMRAM is still the old version and keeps working. You can update from the website.'
}

function Register-YumUpdaterFailure {
    # 5.28.6 (GitHub #39): the staged version counts as failed at once (it would be stopped again), the staged copy is not
    # tried again, and the Updates text says what happened.
    param([string]$Staging,[string]$Message)
    try{ Write-YumLog ('Update not started: {0}' -f $Message) }catch{}
    $ver=$null; try{ $ver=ConvertTo-YumVersion ([IO.File]::ReadAllText((Join-Path $Staging 'VERSION'))) }catch{}
    if($null -ne $ver){
        $why=$(if($Message -match '^Windows security'){ 'Windows security stopped its updater before it could start' }else{ 'its updater stopped before it could install the update' })
        try{
            $n=2; $a=Get-YumUpdateAttempts; if($a -and [string]$a.Version -eq [string]$ver -and $a.PSObject.Properties['Count']){ $n=[math]::Max(2,[int]$a.Count) }
            ([pscustomobject]@{Version=[string]$ver;Count=$n;Last=(Get-Date).ToString('o');Reason=$why;Told=$true} | ConvertTo-Json) | Set-Content -LiteralPath (Get-YumUpdateAttemptsPath) -Encoding UTF8
        }catch{}
    }
    try{ $script:Yum['UpdateInstallNow']=$false; $script:Yum['UpdateStaged']='' }catch{}
    try{ $script:Yum.Ui.UpdateText.Text=$Message; $script:Yum.Ui.UpdateInstall.IsEnabled=$true }catch{}
}

function Test-YumSourceCheckout {
    # 5.18.2: YUMRAM running from a developer's git folder must never be overwritten by an update - the release
    # zip replaced work that was not committed yet. Updates there come from git, not from the updater.
    param([string]$Root=(Get-YumInstallRoot))
    try{ return ([bool]$Root -and (Test-Path -LiteralPath (Join-Path $Root '.git'))) }catch{ return $false }
}

function Sync-YumAppsEntryVersion {
    # 5.28.9: the version in Settings > Apps could stay stale after in-app updates - when the updater's write
    # (Launcher\YumramLauncher.cs SetAppsVersion) failed, an empty catch hid why. At every
    # start - the first, not elevated instance and the administrator one - YUMRAM keeps the entry's version in step with
    # its folder's VERSION, and logs why when it cannot. Only DisplayVersion is ever written, and only when the entry
    # points at this YUMRAM's folder. Returns 'set', 'same', 'no entry', 'other folder', 'no version' or 'failed'.
    param([string]$InstallRoot=(Get-YumInstallRoot))
    $root=([string]$InstallRoot).TrimEnd('\')
    $verFile=$(if($root){ Join-Path $root 'VERSION' }else{ '' })
    if(-not $verFile -or -not [IO.File]::Exists($verFile)){ return 'no version' }
    $rights={ $a='?'; try{ $a=$(if(Test-YumIsElevated){'administrator'}else{'not administrator'}) }catch{}; '{0}, {1}' -f $a,$(if([Environment]::Is64BitProcess){'64-bit'}else{'32-bit'}) }
    $k=$null
    try{
        $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM',$true)
        if($null -eq $k){ return 'no entry' }
        $loc=([string]$k.GetValue('InstallLocation','')).TrimEnd('\')
        # The same folder written two ways is the same folder (a short 8.3 name and its long form - GetFullPath expands it).
        $full={ param([string]$p) if(-not $p){ return '' }; try{ return [IO.Path]::GetFullPath($p).TrimEnd('\') }catch{ return $p.TrimEnd('\') } }
        if(-not [string]::Equals((& $full $loc),(& $full $root),[StringComparison]::OrdinalIgnoreCase)){
            Write-YumLog ('Apps entry: it points at "{0}", not at "{1}"; left as it is [{2}].' -f $loc,$root,(& $rights))
            return 'other folder'
        }
        $v=([IO.File]::ReadAllText($verFile)).Trim()
        $old=[string]$k.GetValue('DisplayVersion','')
        if([string]::Equals($old,$v,[StringComparison]::Ordinal)){ return 'same' }
        $k.SetValue('DisplayVersion',$v)
        Write-YumLog ('Apps entry: version {0} -> {1} [{2}].' -f $(if($old){$old}else{'(none)'}),$v,(& $rights))
        return 'set'
    }catch{
        Write-YumLog ('Apps entry: could not set the version ({0}: {1}) [{2}].' -f $_.Exception.GetType().Name,$_.Exception.Message,(& $rights))
        return 'failed'
    }finally{ if($k){ $k.Close() } }
}

function Test-YumAutoUpdateEnabled {
    # 5.15.3 (user: "whenever an update is available it should get updated"). On unless turned off in Settings.
    if(Test-YumSourceCheckout){ return $false }
    try{ $v=$script:Yum.Config['UpdateAutoInstall']; return (($null -eq $v) -or [bool]$v) -and [bool]$script:Yum.Config['UpdateCheckEnabled'] }catch{ return $false }
}

function Start-YumUpdateDownload {
    # Download + SHA-256 check + unpack in the background (never freezes the window); applying waits for a safe moment.
    param([Parameter(Mandatory=$true)]$Info)
    if($null -ne $script:Yum['UpdateDownloadPs']){return}
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($Shared,[string]$Root,$Info) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Updates.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Shared
        Install-YumUpdate -Info $Info -NoLaunch
    }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root).AddArgument($Info)
    $script:Yum['UpdateDownloadPs']=$ps
    $script:Yum['UpdateDownloadAsync']=$ps.BeginInvoke()
}

function Receive-YumUpdateDownload {
    $ps=$script:Yum['UpdateDownloadPs'];$a=$script:Yum['UpdateDownloadAsync']
    if($null -eq $ps -or $null -eq $a -or -not $a.IsCompleted){return $null}
    $r=$null;try{$r=@($ps.EndInvoke($a))|Select-Object -Last 1}catch{}
    try{$ps.Dispose()}catch{}
    $script:Yum['UpdateDownloadPs']=$null;$script:Yum['UpdateDownloadAsync']=$null
    return $r
}

function Get-YumSafeZipType {
    # 5.28.4 (#17): Launcher\SafeZip.cs, compiled once per session. $false only when the file is missing (old copies).
    if('YumZip.SafeZip' -as [type]){ return $true }
    $src=Join-Path ([string]$script:Yum.Root) 'Launcher\SafeZip.cs'
    if(-not [IO.File]::Exists($src)){ return $false }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -Path $src -ReferencedAssemblies 'System.IO.Compression'
    return $true
}

function Get-YumUpdateInstallBlock {
    # 5.28.5: '' when YUMRAM can install Version over itself; otherwise why not, in plain words. The updater (YUMRAM.exe)
    # refuses a YUMRAM folder that is - or sits inside - a link, which every OneDrive folder is. The failure count was
    # kept in memory only, so each restart downloaded, tried, failed and restarted again: a loop every ~15 minutes.
    # 5.28.6 (GitHub #39): the user's own YUMRAM folder. The no-prompt start runs an admin-only copy in Program Files
    # ($script:Yum.Root), which is never a link - so a YUMRAM in OneDrive downloaded, failed and asked for administrator again.
    param([string]$Version,[string]$Root=(Get-YumInstallRoot))
    try{
        $d=New-Object IO.DirectoryInfo([IO.Path]::GetFullPath($Root))
        while($null -ne $d){
            if($d.Exists -and ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){ return 'YUMRAM is in a OneDrive or linked folder, where it cannot replace its own files' }
            $d=$d.Parent
        }
    }catch{}
    # 5.28.6 (GitHub #39): after going back to the previous version, that version (and older ones) waits for Install and restart.
    $rb=Get-YumUpdateRollback
    if($null -ne $rb){ $c=Compare-YumVersion -A $Version -B ([string]$rb.From); if($null -ne $c -and $c -le 0){ return ('you went back from version {0}, so it is only installed when you press Install and restart' -f $rb.From) } }
    $a=Get-YumUpdateAttempts
    if($a -and [string]$a.Version -eq $Version -and [int]$a.Count -ge 2){ if($a.PSObject.Properties['Reason'] -and [string]$a.Reason){ return [string]$a.Reason }; return 'installing it did not work twice' }
    return ''
}
function Remove-YumUpdateNote {
    # Deletes one of the updater's notes - never the real YUMRAM folder's from a test.
    param([string]$Path)
    try{ if((Get-Command Test-YumTestWritingRealConfig -ErrorAction SilentlyContinue) -and (Test-YumTestWritingRealConfig)){ return }; if([IO.File]::Exists($Path)){ [IO.File]::Delete($Path) } }catch{}
}
function Get-YumUpdateAttemptsPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'update-attempts.json') }
function Get-YumUpdateAttempts {
    try{
        $p=Get-YumUpdateAttemptsPath
        if([IO.File]::Exists($p)){
            $a=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
            # 5.28.6 (GitHub #39): YUMRAM now runs that version (or a newer one), so the install worked - it is not a failed
            # attempt. It was counted as one: going back twice then said "installing it did not work twice".
            $v=$null; if($a -and $a.PSObject.Properties['Version']){ $v=ConvertTo-YumVersion ([string]$a.Version) }
            # 5.29.0: compared with the full version - a test build 5.28.9-r11 has not installed 5.28.9 yet.
            $c=$null; if($null -ne $v){ $c=Compare-YumVersion -A ([string]$script:Yum.Config['Version']) -B ([string]$a.Version) }
            if($null -ne $c -and $c -ge 0){ Remove-YumUpdateNote -Path $p; return $null }
            return $a
        }
    }catch{}
    return $null
}

# --- 5.28.6 (GitHub #39): going back to the previous version ---------------------------------------------------------
# YUMRAM.exe --rollback closes YUMRAM, puts the program files from .previous back (never settings or data) and writes
# update-rollback.json with the version it went back from. That version - or an older one - is then not installed
# automatically (the next check used to install it straight away); a newer version is, and Install and restart always
# is. Once YUMRAM runs that version or a newer one again, the note is removed.
function Get-YumUpdateRollbackPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'update-rollback.json') }
function Get-YumUpdateRollback {
    try{
        $p=Get-YumUpdateRollbackPath
        if(-not [IO.File]::Exists($p)){ return $null }
        $r=[IO.File]::ReadAllText($p) | ConvertFrom-Json
        # 5.29.0: a test build's -rN is kept (gone back from 5.28.9-r11, the published 5.28.9 is newer and still installs).
        $from=''; if($r -and $r.PSObject.Properties['From']){ $from=([string]$r.From).Trim() }
        if(-not (Get-YumVersionParts $from)){ $v=ConvertTo-YumVersion $from; if($null -eq $v){ return $null }; $from=[string]$v }
        $c=Compare-YumVersion -A ([string]$script:Yum.Config['Version']) -B ([string]$from)   # 5.29.0: full version (a test build is older)
        if($null -ne $c -and $c -ge 0){ Remove-YumUpdateNote -Path $p; return $null }
        $to=''; if($r.PSObject.Properties['To']){ $to=[string]$r.To }
        return [pscustomobject]@{From=[string]$from;To=$to}
    }catch{ return $null }
}
function Get-YumRollbackVersion {
    # The version "Go back to the previous version" would put back, or '' when there is none.
    param([string]$Root=(Get-YumInstallRoot))
    try{
        $p=Join-Path $Root '.previous'
        if(-not [IO.File]::Exists((Join-Path $p 'App\YUMRAM.ps1')) -or -not [IO.File]::Exists((Join-Path $p 'VERSION'))){ return '' }
        $txt=([IO.File]::ReadAllText((Join-Path $p 'VERSION'))).Trim(); if(Get-YumVersionParts $txt){ return $txt }   # 5.29.0: with a test build's -rN
        $v=ConvertTo-YumVersion $txt; if($null -eq $v){ return '' }
        return [string]$v
    }catch{ return '' }
}
function Get-YumRollbackQuestion {
    # What "Go back to version ..." asks first. Up to 5.29.2 it also says what the older version does (QA's words, version 2; D-051).
    param([Parameter(Mandatory)][string]$Version)
    $c=Compare-YumVersion -A $Version -B '5.29.2'; $old=''
    if($null -eq $c -or $c -le 0){ $old=("`n`nYUMRAM {0} can delete some of your own files when it cleans up. Switch off ""Automatic weekly clean"" before you go back, and don't press ""Clean selected"" there. It also has other problems that are fixed in the version you have now." -f $Version) }
    return (("Go back to YUMRAM {0}?" -f $Version)+$old+("`n`nYUMRAM closes and opens again as version {0} in a few seconds. Your settings and data stay as they are. The newer version is then only installed when you press Install and restart." -f $Version))
}
function Invoke-YumRollback {
    # For a "Go back to the previous version" button: starts YUMRAM.exe --rollback, which closes this YUMRAM (it saves
    # and puts back what it changed), restores the previous version and starts it. Returns @{Success;Message}.
    $ir=Get-YumInstallRoot
    if(Test-YumSourceCheckout -Root $ir){ return [pscustomobject]@{Success=$false;Message='This YUMRAM runs from a source (git) folder - go back with git.'} }
    $v=Get-YumRollbackVersion -Root $ir
    if(-not $v){ return [pscustomobject]@{Success=$false;Message='There is no previous version to go back to.'} }
    $exe=Join-Path $ir 'YUMRAM.exe'
    if(-not [IO.File]::Exists($exe)){ return [pscustomobject]@{Success=$false;Message='YUMRAM.exe is missing from the YUMRAM folder, so it cannot go back.'} }
    try{ Write-YumLog ('Going back to version {0}.' -f $v) }catch{}
    try{ Start-Process -FilePath $exe -ArgumentList '--rollback' -WorkingDirectory $ir | Out-Null }
    catch{ try{ Write-YumLog ('Going back failed: {0}' -f $_.Exception.Message) }catch{}; return [pscustomobject]@{Success=$false;Message='YUMRAM couldn''t go back to the previous version. Nothing was changed - try again.'} }
    return [pscustomobject]@{Success=$true;Message=('Going back to version {0}: YUMRAM closes now and opens again in a few seconds.' -f $v)}
}

# --- 5.28.6 (GitHub #39): "please close" from YUMRAM.exe --------------------------------------------------------------
# The uninstaller and the rollback could not close a YUMRAM that runs as administrator or sits hidden in the tray. A
# running YUMRAM now listens for this signal (App\YUMRAM.ps1 checks it every second) and closes normally - saving and
# putting back what it changed, as "Exit YUMRAM" does. Your own account may set it (nothing more: close YUMRAM).
$script:YumQuitSignalName='Local\YUMRAM-V5-Quit'
function New-YumQuitSignal {
    try{
        $rights=[System.Security.AccessControl.EventWaitHandleRights]
        $sec=New-Object System.Security.AccessControl.EventWaitHandleSecurity
        $me=[System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $sec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule($me,($rights::Modify -bor $rights::Synchronize -bor $rights::ReadPermissions),[System.Security.AccessControl.AccessControlType]::Allow)))
        foreach($sid in 'S-1-5-18','S-1-5-32-544'){ $sec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)),$rights::FullControl,[System.Security.AccessControl.AccessControlType]::Allow))) }
        $created=$false
        return [System.Threading.EventWaitHandle]::new($false,[System.Threading.EventResetMode]::AutoReset,$script:YumQuitSignalName,[ref]$created,$sec)
    }catch{
        try{ return New-Object System.Threading.EventWaitHandle($false,[System.Threading.EventResetMode]::AutoReset,$script:YumQuitSignalName) }catch{ return $null }
    }
}
function Receive-YumQuitSignal {
    # Only the YUMRAM that holds the "already running" lock answers; $true when it is closing.
    param($Signal)
    if($null -eq $Signal){ return $false }
    $own=$false; try{ $own=[bool]$script:Yum.SingleInstanceOwned }catch{}
    if(-not $own){ return $false }
    if(-not $Signal.WaitOne(0)){ return $false }
    try{ Write-YumLog 'Asked to close by YUMRAM.exe (setup, uninstall or going back to the previous version); closing.' }catch{}
    try{ Exit-YumApp }catch{}
    return $true
}
function Add-YumUpdateAttempt {
    # Counts automatic installs of one version (kept across restarts): a version that never lands is not tried forever.
    param([string]$Version)
    try{
        $a=Get-YumUpdateAttempts; $n=if($a -and [string]$a.Version -eq $Version){ [int]$a.Count+1 }else{ 1 }
        $o=[ordered]@{Version=$Version;Count=$n;Last=(Get-Date).ToString('o')}
        if($a -and [string]$a.Version -eq $Version -and $a.PSObject.Properties['Reason']){ $o.Reason=[string]$a.Reason }   # 5.28.6 (GitHub #39)
        ([pscustomobject]$o | ConvertTo-Json) | Set-Content -LiteralPath (Get-YumUpdateAttemptsPath) -Encoding UTF8
    }catch{}
}

function Get-YumUnfinishedUpdate {
    # 5.29.3 (D-048, D-065): the version of an update that an earlier YUMRAM started and that never landed, or ''. It is said
    # after one try, whether YUMRAM or "Install and restart" started it. '' while that try can still be running (90 seconds),
    # for a try of this YUMRAM itself, and once it was said (Set-YumUnfinishedUpdateTold).
    param([datetime]$Now=(Get-Date),[datetime]$Started=(Get-Process -Id $PID).StartTime)
    try{
        $a=Get-YumUpdateAttempts
        if($null -eq $a -or -not $a.PSObject.Properties['Last'] -or ($a.PSObject.Properties['Told'] -and [bool]$a.Told)){ return '' }
        $last=[datetime]$a.Last
        if($last -ge $Started -or ($Now-$last).TotalSeconds -lt 90){ return '' }
        return [string]$a.Version
    }catch{ return '' }
}
function Set-YumUnfinishedUpdateTold {
    # The count and the reason stay: two tries of one version still stop the automatic ones. The next try is said again.
    try{
        $a=Get-YumUpdateAttempts; if($null -eq $a){ return }
        $a | Add-Member -NotePropertyName Told -NotePropertyValue $true -Force
        ($a | ConvertTo-Json) | Set-Content -LiteralPath (Get-YumUpdateAttemptsPath) -Encoding UTF8
    }catch{}
}

function Get-YumTrustedUpdateExePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'update-trusted.json') }
function Get-YumTrustedUpdateExe {
    # 5.28.5: SHA-256 of the updater programs (YUMRAM.exe) YUMRAM itself downloaded and checked against the signed list.
    # Guard does not flag those while they run from YUMRAM's own update folder (it did: "Worth a look").
    try{ $p=Get-YumTrustedUpdateExePath; if([IO.File]::Exists($p)){ return @(([IO.File]::ReadAllText($p) | ConvertFrom-Json) | ForEach-Object { ([string]$_).ToLowerInvariant() } | Where-Object { $_ -match '^[0-9a-f]{64}$' }) } }catch{}
    return @()
}
function Add-YumTrustedUpdateExe {
    param([string]$Sha256)
    if([string]$Sha256 -notmatch '^[0-9A-Fa-f]{64}$'){ return }
    try{ if((Get-Command Test-YumTestWritingRealConfig -ErrorAction SilentlyContinue) -and (Test-YumTestWritingRealConfig)){ return } }catch{}
    try{
        $all=@(@(Get-YumTrustedUpdateExe | Where-Object { $_ -ne $Sha256.ToLowerInvariant() }) + $Sha256.ToLowerInvariant() | Select-Object -Last 5)
        [IO.File]::WriteAllText((Get-YumTrustedUpdateExePath),(ConvertTo-Json -InputObject @($all)))
    }catch{}
}
function Get-YumUpdateWorkBases {
    # 5.29.3: where an update is downloaded and unpacked, best place first. YUMRAM's own folder (Runtime\Updates), so the
    # new YUMRAM.exe no longer starts from Windows' temporary folder; Temp only when that folder cannot be used (a
    # YUMRAM without administrator rights in a folder it may not write to). The admin-only copy of the no-prompt start
    # keeps using its own admin-only Temp: the user's folder must never feed it.
    $temp=[IO.Path]::GetFullPath([string]$env:TEMP).TrimEnd('\')
    $own=''
    try{
        if(-not [IO.File]::Exists((Join-Path ([string]$script:Yum.Root) 'install-root.txt')) -and [string]$script:Yum.ConfigDirectory){
            $rt=Join-Path ([IO.Path]::GetFullPath([string]$script:Yum.ConfigDirectory)) 'Runtime'; $own=Join-Path $rt 'Updates'
            foreach($d in $rt,$own){ if([IO.Directory]::Exists($d) -and ([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint)){ $own=''; break } }   # never through a link
        }
    }catch{ $own='' }
    if($own){ return @($own,$temp) }
    return @($temp)
}
function Test-YumUpdateWorkPath {
    # True for a path inside one of YUMRAM's own update folders (<place>\YUMRAM-update-<version>[-<12 hex>]\..., where
    # <place> is one of Get-YumUpdateWorkBases).
    param([string]$Path)
    try{ $f=[IO.Path]::GetFullPath([string]$Path) }catch{ return $false }
    foreach($base in @(Get-YumUpdateWorkBases)){
        $t=$base.TrimEnd('\')+'\'
        if($f.StartsWith($t,[StringComparison]::OrdinalIgnoreCase) -and $f.Substring($t.Length) -match '^YUMRAM-update-[0-9][0-9.]*(-[0-9a-f]{12})?\\'){ return $true }
    }
    return $false
}

# ------------------------------------------------------------------ 5.29.0 (TODO, CEO 2026-12-14): the real-time file
# guard watches %TEMP% and scanned every file YUMRAM unpacks there while it updates itself. A file is skipped only when
# BOTH hold: it is in the work folder THIS YUMRAM made for THIS update (kept in memory - no file or folder name can claim
# it), and its SHA-256 right now is the one read from the download that matched the signed manifest. Anything else in
# Temp - a copy of the folder name, a changed file, a file the package does not have - is scanned as before. A file
# changed later fires the watcher again and is then hashed again (and scanned). The record goes when the update fails
# and after an hour.
function Register-YumUpdateWork {
    param([Parameter(Mandatory=$true)][string]$Folder,[Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$ZipSha256)
    $root=[IO.Path]::GetFullPath($Folder).TrimEnd('\')
    $files=New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $files[[IO.Path]::GetFullPath($Zip)]=$ZipSha256.ToLowerInvariant()
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $za=[IO.Compression.ZipFile]::OpenRead($Zip); $sha=[Security.Cryptography.SHA256]::Create()
    try{
        foreach($e in @($za.Entries)){
            if($e.FullName.EndsWith('/')){ continue }
            $rel=$e.FullName.Replace('/','\')
            if($rel -match '(^|\\)\.\.(\\|$)' -or $rel.Contains(':') -or $rel.StartsWith('\')){ continue }   # never skipped (the unpacking refuses those anyway)
            $s=$e.Open(); try{ $h=[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-','').ToLowerInvariant() }finally{ $s.Dispose() }
            $files[[IO.Path]::GetFullPath([IO.Path]::Combine($root,'staging',$rel))]=$h
        }
    }finally{ $sha.Dispose(); $za.Dispose() }
    $script:Yum['UpdateWork']=[pscustomobject]@{Folder=$root;Files=$files;At=[datetime]::UtcNow}
}

function Unregister-YumUpdateWork { try{ $script:Yum['UpdateWork']=$null }catch{} }

function Test-YumOwnUpdateFile {
    # $true only for a file of the update YUMRAM is unpacking right now, unchanged (see Register-YumUpdateWork).
    param([string]$Path)
    $w=$null; try{ $w=$script:Yum['UpdateWork'] }catch{}
    if($null -eq $w){ return $false }
    try{
        if(([datetime]::UtcNow-[datetime]$w.At).TotalMinutes -gt 60){ return $false }
        $f=[IO.Path]::GetFullPath([string]$Path)
        if(-not (Test-YumUpdateWorkPath -Path $f)){ return $false }
        if(-not $f.StartsWith([string]$w.Folder+'\',[StringComparison]::OrdinalIgnoreCase)){ return $false }
        $want=$null; if(-not $w.Files.TryGetValue($f,[ref]$want)){ return $false }
        if(([IO.File]::GetAttributes([string]$w.Folder) -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return $false }
        $fi=New-Object IO.FileInfo $f
        if(-not $fi.Exists -or ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return $false }
        $sha=[Security.Cryptography.SHA256]::Create(); $s=New-Object IO.FileStream($f,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        try{ $h=[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-','').ToLowerInvariant() }finally{ $s.Dispose(); $sha.Dispose() }
        return ($h -ceq $want)
    }catch{ return $false }
}

function Remove-YumOldUpdateFolders {
    # 5.28.5: every update left its work folder (the zip + a full unpacked copy) in Temp - 35 of them on a real PC.
    # Removes YUMRAM's own update folders older than an hour, except the one an update is staged in. Never follows a
    # link: a link (junction / symlink) inside is removed as a link, its target is not touched.
    # 5.29.1 (QA, the owner's update): a folder for the version now running - or an older one - was already applied, so
    # it goes at once (the admin-only copy kept 5.29.0's 1.5 MB staging folder after the restart that came minutes later).
    param([int]$MinAgeMinutes=60)
    $n=0
    $cur=$null; try{ $cur=ConvertTo-YumVersion ([string]$script:Yum.Config.Version) }catch{}
    $keep=''; try{ $s=[string]$script:Yum['UpdateStaged']; if($s){ $keep=[IO.Path]::GetFullPath($s) } }catch{}
    $rmTree=$null
    $rmTree={ param([IO.DirectoryInfo]$D)
        foreach($c in $D.GetFileSystemInfos()){
            if($c.Attributes -band [IO.FileAttributes]::ReparsePoint){ if($c -is [IO.DirectoryInfo]){ [IO.Directory]::Delete($c.FullName,$false) }else{ $c.Delete() }; continue }
            if($c -is [IO.DirectoryInfo]){ & $rmTree $c; continue }
            if($c.Attributes -band [IO.FileAttributes]::ReadOnly){ $c.Attributes=[IO.FileAttributes]::Normal }
            $c.Delete()
        }
        $D.Delete($false)
    }
    try{
        foreach($d in @(Get-YumUpdateWorkBases | Where-Object { [IO.Directory]::Exists($_) } | ForEach-Object { Get-ChildItem -LiteralPath $_ -Directory -Filter 'YUMRAM-update-*' -ErrorAction SilentlyContinue })){
            if($d.Name -notmatch '^YUMRAM-update-[0-9][0-9.]*(-[0-9a-f]{12})?$'){ continue }
            if($d.Attributes -band [IO.FileAttributes]::ReparsePoint){ continue }
            $applied=$false
            if($null -ne $cur -and $d.Name -match '^YUMRAM-update-([0-9][0-9.]*?)(-[0-9a-f]{12})?$'){ $fv=$null; try{ $fv=ConvertTo-YumVersion $Matches[1] }catch{}; $applied=($null -ne $fv -and $fv -le $cur) }
            if(-not $applied -and ((Get-Date)-$d.LastWriteTime).TotalMinutes -lt $MinAgeMinutes){ continue }
            if($keep -and $keep.StartsWith($d.FullName.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ continue }
            try{ & $rmTree $d; $n++ }catch{}
        }
    }catch{}
    if($n){ try{ Write-YumLog ('Removed {0} old update folder(s).' -f $n) }catch{} }
    return $n
}

function Install-YumUpdate {
    # Downloads, verifies and stages the update, then hands over to the new YUMRAM.exe.
    # Returns @{Success;Message;Staging}. With -NoLaunch (tests) it only stages.
    param([Parameter(Mandatory=$true)]$Info,[switch]$NoLaunch,[switch]$NoRestart)
    # 5.28.5: a fresh folder with a random name. The fixed name 'YUMRAM-update-<version>' was cleared with
    # Remove-Item -Recurse while running as administrator, so a link planted there by any program had its target emptied.
    # An existing path is never deleted now; a new name is picked instead.
    $work=''
    try{
        # 5.29.3: in YUMRAM's own folder; the next place is only tried when nothing can be made in the one before.
        foreach($base in @(Get-YumUpdateWorkBases)){
            for($try=0;$try -lt 5 -and -not $work;$try++){
                $cand=Join-Path $base ('YUMRAM-update-{0}-{1}' -f [string]$Info.Latest,[guid]::NewGuid().ToString('N').Substring(0,12))
                try{ if(-not (Test-Path -LiteralPath $cand)){ $di=[IO.Directory]::CreateDirectory($cand); if(-not ($di.Attributes -band [IO.FileAttributes]::ReparsePoint)){ $work=$cand } } }catch{ break }
            }
            if($work){ break }
        }
        if(-not $work){throw 'Could not make a work folder for the update.'}
        # 5.27.7 (issue #9): no valid signed manifest for exactly this version and file = nothing is downloaded.
        $signedSha=Confirm-YumUpdateManifest -Version ([string]$Info.Latest) -ZipName ([string]$Info.ZipName)
        $zip=Join-Path $work ([IO.Path]::GetFileName([string]$Info.ZipName))
        Invoke-YumUpdateRequest -Url ([string]$Info.ZipUrl) -OutFile $zip | Out-Null
        $hash=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToUpperInvariant()
        # 5.28.8 (group 7, part 4): no hashes on screen - they go to the log; the message says what happened and what to do.
        if($hash -ne ([string]$Info.Sha256).ToUpperInvariant()){ try{ Write-YumLog ('Update download refused: published SHA-256 {0}, got {1}.' -f $Info.Sha256,$hash) }catch{}; throw 'The update download was damaged, so YUMRAM didn''t install it. Nothing was changed - try again.' }
        if($hash -ne $signedSha){ try{ Write-YumLog ('Update download refused: signed SHA-256 {0}, got {1}.' -f $signedSha,$hash) }catch{}; throw 'The update download was damaged, so YUMRAM didn''t install it. Nothing was changed - try again.' }
        Register-YumUpdateWork -Folder $work -Zip $zip -ZipSha256 $hash   # 5.29.0: the file guard skips exactly these files, unchanged
        $staging=Join-Path $work 'staging'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        # 5.28.4 (GitHub #17): unpacked with YUMRAM's checked extraction (Launcher\SafeZip.cs) into a fresh folder - no
        # entry can land outside it and nothing is written when one entry is unsafe.
        if(Get-YumSafeZipType){ [void][YumZip.SafeZip]::ExtractToNewFolder($zip,$staging) }
        else{ [IO.Compression.ZipFile]::ExtractToDirectory($zip,$staging) }
        # Accept a zip with a single top-level folder.
        if(-not (Test-Path -LiteralPath (Join-Path $staging 'App\YUMRAM.ps1'))){
            $dirs=@(Get-ChildItem -LiteralPath $staging -Directory)
            if($dirs.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $dirs[0].FullName 'App\YUMRAM.ps1'))){$staging=$dirs[0].FullName}
        }
        if(-not (Test-Path -LiteralPath (Join-Path $staging 'App\YUMRAM.ps1'))){throw 'The update package does not contain App\YUMRAM.ps1.'}
        $ver=ConvertTo-YumVersion ([IO.File]::ReadAllText((Join-Path $staging 'VERSION')))
        if([string]$ver -ne [string]$Info.Latest){throw ('The package says version {0}, but the release is {1}. Nothing was installed.' -f $ver,$Info.Latest)}
        $exe=Join-Path $staging 'YUMRAM.exe'
        if(-not (Test-Path -LiteralPath $exe)){throw 'The update package does not contain YUMRAM.exe.'}
        $fl=New-YumUpdateFileList -Zip $zip -Staging $staging -Out (Join-Path $work 'files.sha256')
        Add-YumTrustedUpdateExe -Sha256 ([string]$fl.Exe)   # 5.28.5: Guard knows this updater is YUMRAM's own
        try{Write-YumLog ('Update {0} downloaded and verified (SHA-256 {1}, {3} files checked); staged in {2}.' -f $Info.Latest,$hash,$staging,$fl.Files)}catch{}
        if($NoLaunch){return [pscustomobject]@{Success=$true;Message='Staged.';Staging=$staging;FileList=$fl.Path;FileListSha256=$fl.Sha256;ExeSha256=$fl.Exe}}
        Invoke-YumApplyStagedUpdate -Staging $staging -NoRestart:$NoRestart -FileList $fl.Path -FileListSha256 $fl.Sha256 -ExeSha256 $fl.Exe
        return [pscustomobject]@{Success=$true;Message=('Installing {0}: YUMRAM closes now and opens again in a few seconds.' -f $Info.Latest);Staging=$staging;FileList=$fl.Path;FileListSha256=$fl.Sha256;ExeSha256=$fl.Exe}
    }catch{
        Unregister-YumUpdateWork
        try{Write-YumLog ('Update failed: {0}' -f $_.Exception.Message)}catch{}
        return [pscustomobject]@{Success=$false;Message=(ConvertTo-YumUpdateFailText -Message $_.Exception.Message);Staging=''}   # 5.28.9 (TODO 174): plain words; the exact reason is logged above
    }
}

# --- background check (never blocks the window) ---
function Start-YumUpdateCheck {
    param([switch]$Force)
    if(-not [bool]$script:Yum['RepoMoveChecked']){ $script:Yum['RepoMoveChecked']=$true; Update-YumRepositoryMove }
    if($null -ne $script:Yum['UpdateCheckPs']){return}
    if(-not $Force -and -not (Test-YumUpdateCheckDue)){return}
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($Shared,[string]$Root) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Updates.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Shared
        Get-YumUpdateInfo
    }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root)
    $script:Yum['UpdateCheckPs']=$ps
    $script:Yum['UpdateCheckAsync']=$ps.BeginInvoke()
}

function Receive-YumUpdateCheck {
    # Called from the UI timer: returns the finished result once, else $null.
    $ps=$script:Yum['UpdateCheckPs'];$a=$script:Yum['UpdateCheckAsync']
    if($null -eq $ps -or $null -eq $a -or -not $a.IsCompleted){return $null}
    $r=$null;try{$r=@($ps.EndInvoke($a))|Select-Object -Last 1}catch{}
    try{$ps.Dispose()}catch{}
    $script:Yum['UpdateCheckPs']=$null;$script:Yum['UpdateCheckAsync']=$null
    if($null -ne $r){
        $script:Yum['UpdateInfo']=$r
        try{Update-YumConfigValue -Name UpdateLastCheck -Value ((Get-Date).ToString('o'))}catch{}
        try{Write-YumLog ('Update check: {0}' -f $r.Message)}catch{}
    }
    return $r
}
