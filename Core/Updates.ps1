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

function Invoke-YumUpdateRequest {
    param([string]$Url,[string]$OutFile)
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
    $current=ConvertTo-YumVersion ([string]$script:Yum.Config.Version)
    $info=[ordered]@{Status='Error';Current=[string]$current;Latest='';Notes='';ZipUrl='';ZipName='';Sha256='';PageUrl='';Message='';CheckedAt=(Get-Date)}
    try{
        # 5.25.0: the first address that answers wins; a 404 or network error moves on to the next one.
        $json=$null; $errs=@(); $all404=$true
        foreach($u in @(Get-YumUpdateFeedUrls)){
            try{ $json=Invoke-YumUpdateRequest -Url $u; if($json){ break } }
            catch{ $m=$_.Exception.Message; $errs+=$m; if($m -notmatch '404'){ $all404=$false } }
        }
        if(-not $json){ if($all404){ throw '404 - no release' }; throw ($errs | Select-Object -Last 1) }
        $rel=$json | ConvertFrom-Json
        $latest=ConvertTo-YumVersion ([string]$rel.tag_name)
        if($null -eq $latest){$info.Message=('The latest release tag "{0}" is not a version number.' -f $rel.tag_name);return [pscustomobject]$info}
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
        if($latest -le $current){$info.Status='UpToDate';$info.Message=('You have the latest version ({0}).' -f $current)}
        elseif(-not $info.ZipUrl){$info.Status='Error';$info.Message=('Version {0} is out, but it has no YUMRAM zip to install. Download it from the release page.' -f $latest)}
        elseif(-not $info.Sha256){$info.Status='Error';$info.Message=('Version {0} is out, but it has no SHA-256 to verify it, so YUMRAM will not install it automatically.' -f $latest)}
        else{$info.Status='Available';$info.Message=('Version {0} is available (you have {1}).' -f $latest,$current)}
    }catch{
        $msg=$_.Exception.Message
        if($msg -match '404'){$info.Status='NoRelease';$info.Message='No YUMRAM release has been published on GitHub yet.'}
        else{$info.Message=('Could not reach GitHub: {0}' -f $msg)}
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
    param([Parameter(Mandatory=$true)][string]$Staging,[switch]$NoRestart,[string]$FileList='',[string]$FileListSha256='',[string]$ExeSha256='')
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
    try{ Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $Staging | Out-Null }
    finally{ if($hold){ $hold.Dispose() } }
}

function Test-YumSourceCheckout {
    # 5.18.2: YUMRAM running from a developer's git folder must never be overwritten by an update - the release
    # zip replaced work that was not committed yet. Updates there come from git, not from the updater.
    param([string]$Root=(Get-YumInstallRoot))
    try{ return ([bool]$Root -and (Test-Path -LiteralPath (Join-Path $Root '.git'))) }catch{ return $false }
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
    param([string]$Version,[string]$Root=[string]$script:Yum.Root)
    try{
        $d=New-Object IO.DirectoryInfo([IO.Path]::GetFullPath($Root))
        while($null -ne $d){
            if($d.Exists -and ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){ return 'YUMRAM is in a OneDrive or linked folder, where it cannot replace its own files' }
            $d=$d.Parent
        }
    }catch{}
    $a=Get-YumUpdateAttempts
    if($a -and [string]$a.Version -eq $Version -and [int]$a.Count -ge 2){ return 'installing it did not work twice' }
    return ''
}
function Get-YumUpdateAttemptsPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'update-attempts.json') }
function Get-YumUpdateAttempts { try{ $p=Get-YumUpdateAttemptsPath; if([IO.File]::Exists($p)){ return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } }catch{}; return $null }
function Add-YumUpdateAttempt {
    # Counts automatic installs of one version (kept across restarts): a version that never lands is not tried forever.
    param([string]$Version)
    try{
        $a=Get-YumUpdateAttempts; $n=if($a -and [string]$a.Version -eq $Version){ [int]$a.Count+1 }else{ 1 }
        ([pscustomobject]@{Version=$Version;Count=$n;Last=(Get-Date).ToString('o')} | ConvertTo-Json) | Set-Content -LiteralPath (Get-YumUpdateAttemptsPath) -Encoding UTF8
    }catch{}
}

function Get-YumTrustedUpdateExePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'update-trusted.json') }
function Get-YumTrustedUpdateExe {
    # 5.28.5: SHA-256 of the updater programs (YUMRAM.exe) YUMRAM itself downloaded and checked against the signed list.
    # Guard does not flag those while they run from YUMRAM's own update folder in Temp (it did: "Worth a look").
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
function Test-YumUpdateWorkPath {
    # True for a path inside one of YUMRAM's own update folders in Temp (%TEMP%\YUMRAM-update-<version>[-<12 hex>]\...).
    param([string]$Path)
    $t=[IO.Path]::GetFullPath([string]$env:TEMP).TrimEnd('\')+'\'
    try{ $f=[IO.Path]::GetFullPath([string]$Path) }catch{ return $false }
    if(-not $f.StartsWith($t,[StringComparison]::OrdinalIgnoreCase)){ return $false }
    return ($f.Substring($t.Length) -match '^YUMRAM-update-[0-9][0-9.]*(-[0-9a-f]{12})?\\')
}

function Remove-YumOldUpdateFolders {
    # 5.28.5: every update left its work folder (the zip + a full unpacked copy) in Temp - 35 of them on a real PC.
    # Removes YUMRAM's own update folders older than an hour, except the one an update is staged in. Never follows a
    # link: a link (junction / symlink) inside is removed as a link, its target is not touched.
    param([int]$MinAgeMinutes=60)
    $n=0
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
        foreach($d in @(Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'YUMRAM-update-*' -ErrorAction SilentlyContinue)){
            if($d.Name -notmatch '^YUMRAM-update-[0-9][0-9.]*(-[0-9a-f]{12})?$'){ continue }
            if($d.Attributes -band [IO.FileAttributes]::ReparsePoint){ continue }
            if(((Get-Date)-$d.LastWriteTime).TotalMinutes -lt $MinAgeMinutes){ continue }
            if($keep -and $keep.StartsWith($d.FullName.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ continue }
            try{ & $rmTree $d; $n++ }catch{}
        }
    }catch{}
    if($n){ try{ Write-YumLog ('Removed {0} old update folder(s) from Temp.' -f $n) }catch{} }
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
        for($try=0;$try -lt 5 -and -not $work;$try++){
            $cand=Join-Path $env:TEMP ('YUMRAM-update-{0}-{1}' -f [string]$Info.Latest,[guid]::NewGuid().ToString('N').Substring(0,12))
            if(-not (Test-Path -LiteralPath $cand)){ $di=[IO.Directory]::CreateDirectory($cand); if(-not ($di.Attributes -band [IO.FileAttributes]::ReparsePoint)){ $work=$cand } }
        }
        if(-not $work){throw 'Could not make a work folder for the update.'}
        # 5.27.7 (issue #9): no valid signed manifest for exactly this version and file = nothing is downloaded.
        $signedSha=Confirm-YumUpdateManifest -Version ([string]$Info.Latest) -ZipName ([string]$Info.ZipName)
        $zip=Join-Path $work ([IO.Path]::GetFileName([string]$Info.ZipName))
        Invoke-YumUpdateRequest -Url ([string]$Info.ZipUrl) -OutFile $zip | Out-Null
        $hash=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToUpperInvariant()
        if($hash -ne ([string]$Info.Sha256).ToUpperInvariant()){throw ('The download does not match its published SHA-256 (expected {0}, got {1}). Nothing was installed.' -f $Info.Sha256,$hash)}
        if($hash -ne $signedSha){throw ('The download does not match its signed SHA-256 (signed {0}, got {1}). Nothing was installed.' -f $signedSha,$hash)}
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
        try{Write-YumLog ('Update failed: {0}' -f $_.Exception.Message)}catch{}
        return [pscustomobject]@{Success=$false;Message=$_.Exception.Message;Staging=''}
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
