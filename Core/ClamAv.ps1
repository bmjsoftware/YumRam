#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.19.0: ClamAV - the open-source virus scanner (Cisco Talos, GPL) - as YUMRAM's own scanner.
# YUMRAM downloads the official Windows build from Cisco's GitHub releases, checks its SHA-256 against the digest
# GitHub publishes, unpacks only the program files into YUMRAM's own folder (no installer, no administrator),
# keeps the virus list there too, scans with live progress and moves what it finds into its own quarantine
# (restore or delete later). Honest limits: ClamAV scans when you ask; it has no real-time guard on Windows, and
# independent tests find it catches fewer threats than commercial antivirus - your antivirus keeps running.

$script:YumClamReleaseApi='https://api.github.com/repos/Cisco-Talos/clamav/releases/latest'

function Get-YumClamAvPaths {
    # Everything ClamAV-related lives in <YUMRAM settings>\clamav: engine, virus list, quarantine, logs.
    $base=Join-Path $script:Yum.ConfigDirectory 'clamav'
    $db=Join-Path $base 'database'; $q=Join-Path $base 'quarantine'; $engine=Join-Path $base 'engine'
    foreach($d in $base,$db,$q){ if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) } }
    $conf=Join-Path $base 'freshclam.conf'
    $want=@(('DatabaseDirectory "{0}"' -f $db),'DatabaseMirror database.clamav.net','ConnectTimeout 30','ReceiveTimeout 300')
    $certs=Join-Path $engine 'certs'; if([IO.Directory]::Exists($certs)){ $want+=('CVDCertsDirectory "{0}"' -f $certs) }
    $have=@(); try{ if([IO.File]::Exists($conf)){ $have=[IO.File]::ReadAllLines($conf) } }catch{}
    if(($have -join "`n") -ne ($want -join "`n")){ [IO.File]::WriteAllLines($conf,[string[]]$want) }
    return [pscustomobject]@{Base=$base;Engine=$engine;Database=$db;Quarantine=$q;QuarantineIndex=(Join-Path $q 'index.json');Config=$conf;Log=(Join-Path $base 'last-scan.txt');State=(Join-Path $base 'state.json')}
}

function Find-YumClamAv {
    # YUMRAM's own copy first, then a ClamAV you installed yourself.
    $p=$null; try{ $p=Get-YumClamAvPaths }catch{}
    $dirs=@(); if($p){ $dirs+=$p.Engine }
    $dirs+=@((Join-Path $env:ProgramFiles 'ClamAV'),(Join-Path ${env:ProgramFiles(x86)} 'ClamAV'))
    foreach($d in $dirs){
        $f=Join-Path $d 'clamscan.exe'
        if($d -and [IO.File]::Exists($f)){ return [pscustomobject]@{Folder=$d;ClamScan=$f;FreshClam=(Join-Path $d 'freshclam.exe');Own=($p -and $d -eq $p.Engine)} }
    }
    $c=Get-Command clamscan.exe -ErrorAction SilentlyContinue
    if($c){ $d=Split-Path $c.Source; return [pscustomobject]@{Folder=$d;ClamScan=$c.Source;FreshClam=(Join-Path $d 'freshclam.exe');Own=$false} }
    return $null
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

function Get-YumClamAvLatestAsset {
    # The official Windows build of the newest ClamAV release, with GitHub's SHA-256 of the file.
    param([string]$Arch=$(if($env:PROCESSOR_ARCHITECTURE -eq 'ARM64'){'arm64'}elseif([Environment]::Is64BitOperatingSystem){'x64'}else{'win32'}))
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $r=Invoke-RestMethod -Uri $script:YumClamReleaseApi -Headers @{'User-Agent'='YUMRAM-PC-care';'Accept'='application/vnd.github+json'} -TimeoutSec 30
    $a=$r.assets | Where-Object { [string]$_.name -match ('\.win\.{0}\.zip$' -f [regex]::Escape($Arch)) } | Select-Object -First 1
    if($null -eq $a){ throw ('No ClamAV Windows {0} download in release {1}.' -f $Arch,$r.tag_name) }
    $sha=''; if([string]$a.digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToUpperInvariant() }
    if(-not $sha){ throw 'GitHub did not publish a SHA-256 for the ClamAV download, so YUMRAM will not install it.' }
    return [pscustomobject]@{Version=([string]$r.tag_name -replace '^clamav-','');Name=[string]$a.name;Url=[string]$a.browser_download_url;Size=[long]$a.size;Sha256=$sha}
}

function Get-YumClamAvKeepEntry {
    # Program files only: no debug symbols (.pdb, ~470 MB more), libraries for developers, headers or the manual.
    param([string]$RelativePath)
    $r=$RelativePath -replace '\\','/'
    if($r -match '(^|/)(include|UserManual|conf_examples)/'){ return $false }
    if($r -match '\.(pdb|lib)$'){ return $false }
    return ($r -match '\.(exe|dll)$' -or $r -match '(^|/)certs/.+' -or $r -match '(^|/)(COPYING[^/]*|README\.md|NEWS\.md)$' -or $r -match '(^|/)COPYING/.+')
}

function Install-YumClamAv {
    # Download -> SHA-256 check -> unpack the program files -> swap in. $Progress (synchronized hashtable) gets
    # Done/Total bytes and a Step text for the progress bar. Returns @{Success;Message;Version}.
    param($Progress,$Asset)
    $p=Get-YumClamAvPaths
    $tmp=Join-Path $p.Base ('download-'+[guid]::NewGuid().ToString('N'))
    try{
        if($null -eq $Asset){ if($Progress){$Progress.Step='Asking GitHub for the newest ClamAV…'}; $Asset=Get-YumClamAvLatestAsset }
        [void][IO.Directory]::CreateDirectory($tmp)
        $zip=Join-Path $tmp $Asset.Name
        if($Progress){ $Progress.Step=('Downloading ClamAV {0} from Cisco''s GitHub…' -f $Asset.Version); $Progress.Total=[long]$Asset.Size; $Progress.Done=0L }
        $req=[Net.HttpWebRequest]::Create($Asset.Url); $req.UserAgent='YUMRAM-PC-care'; $req.Timeout=60000; $req.ReadWriteTimeout=120000
        $resp=$req.GetResponse(); $in=$resp.GetResponseStream(); $out=[IO.File]::Create($zip)
        try{ $buf=New-Object byte[] 262144; while(($n=$in.Read($buf,0,$buf.Length)) -gt 0){ $out.Write($buf,0,$n); if($Progress){ $Progress.Done=[long]$Progress.Done+$n; if($Progress['Cancel']){ throw 'Cancelled.' } } } }
        finally{ $out.Dispose(); $in.Dispose(); $resp.Close() }
        if($Progress){ $Progress.Step='Checking the download (SHA-256)…' }
        $h=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToUpperInvariant()
        if($h -ne $Asset.Sha256){ throw ('The download does not match the SHA-256 GitHub published (expected {0}, got {1}). Nothing was installed.' -f $Asset.Sha256,$h) }
        if($Progress){ $Progress.Step='Unpacking the program files…' }
        $new=Join-Path $tmp 'engine'; [void][IO.Directory]::CreateDirectory($new)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z=[IO.Compression.ZipFile]::OpenRead($zip)
        try{
            foreach($e in $z.Entries){
                if(-not $e.Name){ continue }
                $rel=[string]$e.FullName; $parts=$rel -split '/'; if($parts.Count -gt 1 -and $parts[0] -match '^clamav-'){ $rel=($parts[1..($parts.Count-1)] -join '/') }
                if(-not (Get-YumClamAvKeepEntry -RelativePath $rel)){ continue }
                $dest=[IO.Path]::GetFullPath((Join-Path $new ($rel -replace '/','\')))
                if(-not $dest.StartsWith($new,[StringComparison]::OrdinalIgnoreCase)){ continue }   # no "..\" tricks
                [void][IO.Directory]::CreateDirectory((Split-Path $dest))
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e,$dest,$true)
            }
        }finally{ $z.Dispose() }
        if(-not [IO.File]::Exists((Join-Path $new 'clamscan.exe'))){ throw 'The ClamAV package has no clamscan.exe. Nothing was installed.' }
        # Swap in (the old copy is removed only after the new one is in place).
        $old=$p.Engine+'.old'
        if([IO.Directory]::Exists($old)){ Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
        if([IO.Directory]::Exists($p.Engine)){ [IO.Directory]::Move($p.Engine,$old) }
        [IO.Directory]::Move($new,$p.Engine)
        if([IO.Directory]::Exists($old)){ Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
        [void](Get-YumClamAvPaths)   # writes the certificates folder into freshclam.conf
        Set-YumClamAvState -Values @{EngineVersion=$Asset.Version;Installed=(Get-Date).ToString('o')}
        try{ Write-YumLog ('ClamAV {0} installed in {1} (SHA-256 {2} matches GitHub).' -f $Asset.Version,$p.Engine,$h) }catch{}
        return [pscustomobject]@{Success=$true;Message=('ClamAV {0} is ready.' -f $Asset.Version);Version=$Asset.Version}
    }catch{
        try{ Write-YumLog ('ClamAV install failed: {0}' -f $_.Exception.Message) }catch{}
        return [pscustomobject]@{Success=$false;Message=$_.Exception.Message;Version=''}
    }finally{
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-YumClamAvDatabaseInfo {
    # Which virus lists are there and how new. daily.* changes every day; main/bytecode rarely.
    $p=Get-YumClamAvPaths
    $files=@(Get-ChildItem -LiteralPath $p.Database -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cvd','.cld','.cud' })
    $any=@(Get-ChildItem -LiteralPath $p.Database -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(cvd|cld|cud|hdb|hsb|ndb|ldb|mdb|msb|cdb|ign2|fp|sfp)$' }).Count -gt 0
    if(-not $files.Count){ return [pscustomobject]@{Ready=$false;HasAny=$any;Updated=$null;Files=0;SizeMB=0;Text='No virus list yet';AgeDays=999} }
    $newest=($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    $mb=[math]::Round((($files | Measure-Object Length -Sum).Sum)/1MB)
    $age=((Get-Date)-$newest).TotalDays
    $txt=if($age -lt 1){'up to date (today)'}elseif($age -lt 2){'from yesterday'}else{'{0:N0} days old' -f $age}
    return [pscustomobject]@{Ready=$true;HasAny=$true;Updated=$newest;Files=$files.Count;SizeMB=$mb;Text=$txt;AgeDays=$age}
}

function Update-YumClamAvDatabase {
    # freshclam downloads only what changed (a few MB a day; ~110 MB the first time). Returns @{Success;Message}.
    param($Progress)
    $c=Find-YumClamAv; if($null -eq $c){ return [pscustomobject]@{Success=$false;Message='ClamAV is not installed.'} }
    $p=Get-YumClamAvPaths
    if($Progress){ $Progress.Step='Updating the virus list (the first time is about 110 MB)…' }
    $out=@(& $c.FreshClam ('--config-file='+$p.Config) '--stdout' '--no-warnings' 2>&1 | ForEach-Object { [string]$_ })
    $code=$LASTEXITCODE
    try{ [IO.File]::WriteAllLines((Join-Path $p.Base 'last-update.txt'),[string[]]$out) }catch{}
    $info=Get-YumClamAvDatabaseInfo
    if($code -eq 0 -or ($info.Ready -and $info.AgeDays -lt 1)){
        Set-YumClamAvState -Values @{DatabaseChecked=(Get-Date).ToString('o')}
        $extra=''; try{ if($Progress){ $Progress.Step='Updating YUMRAM''s own threat rules…' }; $td=Update-YumThreatDb; if($td.Success -and $script:Yum.Config['ClamYumramDb'] -ne $false){ $extra=' '+[string]$td.Message } }catch{}
        return [pscustomobject]@{Success=$true;Message=('Virus list {0} ({1} MB).{2}' -f $info.Text,$info.SizeMB,$extra)}
    }
    $why=@($out | Where-Object { $_ -match 'ERROR|WARNING|Can''t|failed|cool-down|rate' } | Select-Object -First 2) -join ' '
    if($out -join ' ' -match '429|cool-down|rate limit'){ $why='The ClamAV servers asked YUMRAM to wait (they limit downloads). Try again in an hour.' }
    return [pscustomobject]@{Success=$false;Message=$(if($why){$why}else{'freshclam exit code {0}' -f $code})}
}

# 5.27.2 (user: "create our own base from these open sources"): YUMRAM's own threat database - malware rules built and
# false-alarm-tested every day on GitHub (Tools\Build-ThreatDb.ps1), loaded by ClamAV next to its official list.
$script:YumThreatDbApi='https://api.github.com/repos/bmjsoftware/YumRam/releases/tags/threat-db'
function Get-YumThreatDbFolder {
    # 5.27.6: the threat database has its own folder - YUMRAM's own scanner reads it with or without ClamAV.
    $d=Join-Path $script:Yum.ConfigDirectory 'threat-db'
    if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) }
    return $d
}
function Get-YumThreatDbInfo {
    # What is installed: @{Version;RuleFiles;Hashes;Built} from its manifest, or $null.
    try{ $m=Join-Path (Get-YumThreatDbFolder) 'yumram-threat-db.json'; if([IO.File]::Exists($m)){ return (Get-Content -LiteralPath $m -Raw | ConvertFrom-Json) } }catch{}
    return $null
}
function Sync-YumThreatDbToClamAv {
    # While ClamAV is still installed it loads the same rules from its own database folder.
    try{
        if($null -eq (Find-YumClamAv)){ return }
        $db=(Get-YumClamAvPaths).Database; $src=Get-YumThreatDbFolder
        foreach($old in @(Get-ChildItem -LiteralPath $db -File -Filter 'yumram*')){ Remove-Item -LiteralPath $old.FullName -Force }
        if($script:Yum.Config['ClamYumramDb'] -eq $false){ return }
        # Newer databases list the files ClamAV can load (most use the pe module, which only YUMRAM's engine reads).
        $want=$null; try{ $m=Get-YumThreatDbInfo; if($m -and $m.PSObject.Properties['ClamAvFiles']){ $want=@($m.ClamAvFiles) } }catch{}
        foreach($f in @(Get-ChildItem -LiteralPath $src -File -Filter 'yumram*')){
            if($f.Name -notmatch '\.(yar|hsb)$'){ continue }
            if($null -ne $want -and $want -notcontains $f.Name){ continue }
            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $db $f.Name) -Force
        }
    }catch{}
}
function Update-YumThreatDb {
    # Downloads the newest YUMRAM threat database when it changed. Only yumram_*.yar / .hsb files and the manifest are
    # accepted, after the SHA-256 GitHub publishes for the download matches. Returns @{Success;Message;Changed}.
    # 5.27.6: installed into YUMRAM's own threat-db folder (YUMRAM's scanner), then copied for ClamAV if it is there.
    # The ClamYumramDb switch now only decides whether ClamAV gets a copy; YUMRAM's own scanner always uses it.
    $dest=Get-YumThreatDbFolder
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r=Invoke-RestMethod -Uri $script:YumThreatDbApi -Headers @{'User-Agent'='YUMRAM-PC-care';'Accept'='application/vnd.github+json'} -TimeoutSec 30
        $a=$r.assets | Where-Object { [string]$_.name -eq 'yumram-threat-db.zip' } | Select-Object -First 1
        if($null -eq $a){ return [pscustomobject]@{Success=$false;Changed=$false;Message='The YUMRAM threat database is not published yet.'} }
        $sha=''; if([string]$a.digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToLowerInvariant() }
        if(-not $sha){ return [pscustomobject]@{Success=$false;Changed=$false;Message='GitHub gave no SHA-256 for the threat database, so it was not installed.'} }
        $st=Get-YumClamAvState; $have=''; try{ if($st -and $st.PSObject.Properties['ThreatDbSha']){ $have=[string]$st.ThreatDbSha } }catch{}
        $info=Get-YumThreatDbInfo
        if($have -eq $sha -and $null -ne $info){ Sync-YumThreatDbToClamAv; return [pscustomobject]@{Success=$true;Changed=$false;Message=('YUMRAM threat database is current ({0} rule files).' -f $info.RuleFiles)} }
        $tmp=Join-Path $env:TEMP ('yum-tdb-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
        try{
            $zip=Join-Path $tmp 'db.zip'
            $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'; try{ $wc.DownloadFile([string]$a.browser_download_url,$zip) } finally { $wc.Dispose() }
            if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha){ throw 'The download does not match its published SHA-256 - not installed.' }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $x=Join-Path $tmp 'x'; [IO.Compression.ZipFile]::ExtractToDirectory($zip,$x)
            $files=@(Get-ChildItem -LiteralPath $x -File)
            $bad=@($files | Where-Object { $_.Name -notmatch '^(yumram_[A-Za-z0-9_-]+\.(yar|hsb)|yumram_disabled\.txt|yumram-threat-db\.json)$' })
            if($bad.Count -or -not @($files | Where-Object { $_.Name -eq 'yumram-threat-db.json' }).Count){ throw 'Unexpected files in the threat database - not installed.' }
            foreach($old in @(Get-ChildItem -LiteralPath $dest -File -Filter 'yumram*')){ Remove-Item -LiteralPath $old.FullName -Force }
            foreach($f in $files){ Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $dest $f.Name) -Force }
        } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        Set-YumClamAvState -Values @{ThreatDbSha=$sha;ThreatDbChecked=(Get-Date).ToString('o')}
        Sync-YumThreatDbToClamAv
        $info=Get-YumThreatDbInfo
        return [pscustomobject]@{Success=$true;Changed=$true;Message=('YUMRAM threat database {0}: {1} rule files{2}.' -f $info.Version,$info.RuleFiles,$(if([int]$info.Hashes){', {0:N0} malware hashes' -f [int]$info.Hashes}else{''}))}
    }catch{ return [pscustomobject]@{Success=$false;Changed=$false;Message=('YUMRAM threat database not updated: {0}' -f $_.Exception.Message)} }
}
function Remove-YumThreatDb {
    # Turned off: ClamAV goes back to its official list only (YUMRAM's own scanner keeps its copy).
    try{ $p=Get-YumClamAvPaths; foreach($old in @(Get-ChildItem -LiteralPath $p.Database -File -Filter 'yumram*' -ErrorAction SilentlyContinue)){ Remove-Item -LiteralPath $old.FullName -Force } }catch{}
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
            # Programs that start with Windows (Run keys) - the files themselves.
            foreach($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'){
                try{ $props=(Get-ItemProperty -LiteralPath $k -ErrorAction Stop).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }
                    foreach($pr in $props){ $m=[regex]::Match([string]$pr.Value,'^\s*"?([^"]+?\.exe)'); if($m.Success){ & $add ([Environment]::ExpandEnvironmentVariables($m.Groups[1].Value)) } } }catch{}
            }
        }
    }
    return ,$t.ToArray()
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

function ConvertFrom-YumClamScanOutput {
    # clamscan prints "C:\path\file.exe: Win.Trojan.Agent-123 FOUND" for each detection.
    param([string[]]$Lines)
    @($Lines | ForEach-Object { $m=[regex]::Match([string]$_,'^(.+?):\s+(.+?)\s+FOUND\s*$'); if($m.Success){ [pscustomobject]@{Path=$m.Groups[1].Value;Threat=$m.Groups[2].Value} } })
}

function Invoke-YumClamScan {
    # Runs clamscan with live progress into $Shared (synchronized hashtable): Files, Current, Found (list),
    # Phase, Cancel. Loading the virus list takes 20-60 s and ~1 GB RAM (it is released when the scan ends).
    # Measured on a laptop: 6,439 files / 18.5 GB of Downloads in 20 minutes.
    param([string[]]$Targets,$Shared,[string[]]$ExtraDatabases=@())
    $c=Find-YumClamAv; if($null -eq $c){ throw 'ClamAV is not installed.' }
    $p=Get-YumClamAvPaths
    $list=Join-Path $p.Base 'scan-list.txt'; [IO.File]::WriteAllLines($list,[string[]]$Targets)
    $cargs=@('-r','--stdout',('--database='+$p.Database),('--file-list='+$list),'--max-filesize=200M','--max-scansize=400M',('--exclude-dir='+[regex]::Escape($p.Base)))
    foreach($x in $ExtraDatabases){ $cargs+=('--database='+$x) }
    $psi=New-Object Diagnostics.ProcessStartInfo; $psi.FileName=$c.ClamScan; $psi.Arguments=(($cargs | ForEach-Object { if($_ -match '\s'){ '"{0}"' -f $_ }else{ $_ } }) -join ' ')
    $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.CreateNoWindow=$true; $psi.WorkingDirectory=$c.Folder
    $Shared.Phase='Loading the virus list…'; $Shared.Files=0; $Shared.Started=Get-Date
    $proc=[Diagnostics.Process]::Start($psi)
    $errTask=$proc.StandardError.ReadToEndAsync()
    $log=New-Object System.Collections.Generic.List[string]; $summary=$false
    try{
        while($null -ne ($line=$proc.StandardOutput.ReadLine())){
            if($Shared['Cancel']){ try{ $proc.Kill() }catch{}; break }
            if($line -match '^-+ SCAN SUMMARY -+$'){ $summary=$true }
            if($summary){ $log.Add($line); continue }
            $m=[regex]::Match($line,'^(.+?):\s+(.+?)\s+FOUND\s*$')
            if($m.Success){ [void]$Shared.Found.Add([pscustomobject]@{Path=$m.Groups[1].Value;Threat=$m.Groups[2].Value}); $log.Add($line) }
            if($line -match ':\s+(OK|Empty file|.+ FOUND)\s*$'){ $Shared.Files=[int]$Shared.Files+1; $Shared.Current=($line -replace ':\s+(OK|Empty file|.+ FOUND)\s*$',''); $Shared.Phase='Scanning' }
        }
        $proc.WaitForExit()
    }finally{ try{ if(-not $proc.HasExited){ $proc.Kill() } }catch{} }
    $err=''; try{ $err=[string]$errTask.Result }catch{}
    try{ [IO.File]::WriteAllLines($p.Log,[string[]]@(@(('YUMRAM ClamAV scan {0:u}' -f (Get-Date)),('Scanned: '+($Targets -join '; ')))+$log)) }catch{}
    $exit=$proc.ExitCode
    # clamscan: 0 = nothing found, 1 = something found, 2 = an error. A finished scan with a few unreadable files
    # (in use, protected) also ends with 2 - that is still a finished scan; the count is reported.
    $errs=0; foreach($x in $log){ if($x -match '^Total errors:\s*(\d+)'){ $errs=[int]$Matches[1] } }
    $ok=($exit -in 0,1) -or [bool]$Shared['Cancel'] -or ($exit -eq 2 -and [int]$Shared.Files -gt 0)
    $msg=if($Shared['Cancel']){'Stopped.'}elseif($exit -eq 2 -and $Shared.Files -eq 0){ 'ClamAV could not scan: {0}' -f (($err -split "`n" | Where-Object { $_ -match 'ERROR' } | Select-Object -First 1) -replace '^\s*ERROR:\s*','') }else{''}
    $vals=@{LastScan=(Get-Date).ToString('o');LastScanFiles=[int]$Shared.Files;LastScanFound=[int]$Shared.Found.Count;LastScanKind=[string]$Shared['Kind']}
    if([string]$Shared['Kind'] -in 'Quick','Full' -and -not $Shared['Cancel']){ $vals.LastRealScan=(Get-Date).ToString('o') }   # 5.25.1: the weekly scan counts from here
    Set-YumClamAvState -Values $vals
    return [pscustomobject]@{Success=$ok;Exit=$exit;Files=[int]$Shared.Files;Found=@($Shared.Found);Message=$msg;Log=$p.Log;Errors=$errs}
}

# ------------------------------------------------------------------ quarantine
function Get-YumQuarantine {
    $p=Get-YumClamAvPaths
    try{ if([IO.File]::Exists($p.QuarantineIndex)){ return @((Get-Content -LiteralPath $p.QuarantineIndex -Raw | ConvertFrom-Json) | Where-Object { $null -ne $_ -and [IO.File]::Exists((Join-Path $p.Quarantine ([string]$_.Id+'.quarantine'))) }) } }catch{}
    return @()
}

function Save-YumQuarantineIndex {
    param([object[]]$Items)
    $p=Get-YumClamAvPaths
    ConvertTo-Json -InputObject @($Items) -Depth 3 | Set-Content -LiteralPath $p.QuarantineIndex -Encoding UTF8
}

function Move-YumToQuarantine {
    # Moves the file into YUMRAM's quarantine with a harmless name (it cannot run from there). Restorable.
    param([Parameter(Mandatory=$true)][string]$Path,[string]$Threat='')
    try{
        if(-not [IO.File]::Exists($Path)){ return [pscustomobject]@{Success=$false;Message='The file is not there any more.'} }
        $p=Get-YumClamAvPaths
        $id=[guid]::NewGuid().ToString('N')
        $fi=Get-Item -LiteralPath $Path -Force
        $hash=''; try{ $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }catch{}
        if($fi.Attributes -band [IO.FileAttributes]::ReadOnly){ $fi.Attributes=$fi.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly) }
        [IO.File]::Move($Path,(Join-Path $p.Quarantine ($id+'.quarantine')))
        $items=@(Get-YumQuarantine)+@([pscustomobject]@{Id=$id;Original=$Path;Threat=$Threat;Size=[long]$fi.Length;Sha256=$hash;Date=(Get-Date).ToString('o')})
        Save-YumQuarantineIndex -Items $items
        try{ Write-YumLog ('ClamAV: moved {0} ({1}) to quarantine.' -f $Path,$Threat) }catch{}
        return [pscustomobject]@{Success=$true;Message='Moved to quarantine. You can put it back or delete it for good.';Id=$id}
    }catch [UnauthorizedAccessException]{
        return [pscustomobject]@{Success=$false;Message='Windows did not allow it (the file is in a protected folder or in use). Run YUMRAM as administrator, or close the program using it.'}
    }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }
}

function Restore-YumFromQuarantine {
    param([Parameter(Mandatory=$true)][string]$Id)
    $p=Get-YumClamAvPaths; $items=@(Get-YumQuarantine); $it=$items | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if($null -eq $it){ return [pscustomobject]@{Success=$false;Message='Not in quarantine.'} }
    try{
        $dest=[string]$it.Original
        if([IO.File]::Exists($dest)){ $dest=Join-Path (Split-Path $dest) ('{0} (restored){1}' -f [IO.Path]::GetFileNameWithoutExtension($dest),[IO.Path]::GetExtension($dest)) }
        [void][IO.Directory]::CreateDirectory((Split-Path $dest))
        [IO.File]::Move((Join-Path $p.Quarantine ($Id+'.quarantine')),$dest)
        Save-YumQuarantineIndex -Items @($items | Where-Object { $_.Id -ne $Id })
        return [pscustomobject]@{Success=$true;Message=('Put back: {0}' -f $dest)}
    }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }
}

function Remove-YumQuarantineItem {
    param([Parameter(Mandatory=$true)][string]$Id)
    $p=Get-YumClamAvPaths; $items=@(Get-YumQuarantine)
    try{
        $f=Join-Path $p.Quarantine ($Id+'.quarantine'); if([IO.File]::Exists($f)){ [IO.File]::Delete($f) }
        Save-YumQuarantineIndex -Items @($items | Where-Object { $_.Id -ne $Id })
        return [pscustomobject]@{Success=$true;Message='Deleted for good.'}
    }catch{ return [pscustomobject]@{Success=$false;Message=$_.Exception.Message} }
}
