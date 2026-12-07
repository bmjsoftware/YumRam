#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Virus-scan plumbing for YUMRAM's own scanner (Core\YumScan.ps1): the daily threat database, scan targets, USB
# checks and the quarantine. 5.19.0-5.27.7 also downloaded and ran ClamAV; 5.27.8 retired it (user: "it should just
# be our antivirus") - YUMRAM no longer downloads, updates or runs ClamAV, and Remove-YumOldClamAv deletes the copy an
# earlier version left behind. The folder keeps its old name (clamav) so the quarantine and state stay where they were.


function Get-YumClamAvPaths {
    # <YUMRAM settings>\clamav: quarantine and scan state (the name is from when ClamAV was used; kept so nothing moves).
    $base=Join-Path $script:Yum.ConfigDirectory 'clamav'
    $q=Join-Path $base 'quarantine'
    foreach($d in $base,$q){ if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) } }
    return [pscustomobject]@{Base=$base;Engine=(Join-Path $base 'engine');Database=(Join-Path $base 'database');Quarantine=$q;QuarantineIndex=(Join-Path $q 'index.json');Log=(Join-Path $base 'last-scan.txt');State=(Join-Path $base 'state.json')}
}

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
    $busy=@(Get-Process -Name clamscan,freshclam,clamd -ErrorAction SilentlyContinue | Where-Object { try{ $_.Path -and $_.Path.StartsWith($script:Yum.ConfigDirectory,[StringComparison]::OrdinalIgnoreCase) }catch{ $false } })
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
function Get-YumThreatDbFolder {
    # 5.27.6: the threat database has its own folder - YUMRAM's own scanner reads it.
    $d=Join-Path $script:Yum.ConfigDirectory 'threat-db'
    if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) }
    return $d
}
function Get-YumThreatDbInfo {
    # What is installed: @{Version;RuleFiles;Hashes;Built} from its manifest, or $null.
    try{ $m=Join-Path (Get-YumThreatDbFolder) 'yumram-threat-db.json'; if([IO.File]::Exists($m)){ return (Get-Content -LiteralPath $m -Raw | ConvertFrom-Json) } }catch{}
    return $null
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

function Update-YumBadExtensionList {
    # 5.27.8: the known-malicious browser extension list (MalExt Sentry, CC BY 4.0), published next to the threat database.
    # Downloaded only when it changed, after GitHub's SHA-256 matches; must hold only extension IDs.
    param($Release)
    $a=@($Release.assets | Where-Object { [string]$_.name -eq 'yumram-extensions.txt' })[0]
    if($null -eq $a -or [long]$a.size -gt 5MB){ return $false }
    $sha=''; if([string]$a.digest -match '^sha256:([0-9a-fA-F]{64})$'){ $sha=$Matches[1].ToLowerInvariant() }; if(-not $sha){ return $false }
    $dest=Join-Path (Get-YumThreatDbFolder) 'extensions.txt'
    $st=Get-YumClamAvState; $have=''; try{ if($st -and $st.PSObject.Properties['ExtListSha']){ $have=[string]$st.ExtListSha } }catch{}
    if($have -eq $sha -and [IO.File]::Exists($dest)){ return $false }
    $wc=New-Object Net.WebClient; $wc.Headers['User-Agent']='YUMRAM-PC-care'; $wc.Encoding=[Text.Encoding]::UTF8
    $data=$null; try{ $data=$wc.DownloadData([string]$a.browser_download_url) } finally { $wc.Dispose() }
    $got=([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($data)) -replace '-','').ToLowerInvariant()
    if($got -ne $sha){ throw 'The extension list does not match its published SHA-256.' }
    $text=[Text.Encoding]::UTF8.GetString($data)
    if((Test-YumBadExtensionListText -Text $text) -lt 100){ throw 'The extension list is not in the expected format.' }
    [IO.File]::WriteAllText($dest,$text,(New-Object Text.UTF8Encoding $false))
    Set-YumClamAvState -Values @{ExtListSha=$sha}
    return $true
}

function Update-YumThreatDb {
    # Downloads the newest YUMRAM threat database when it changed. Only yumram_*.yar / .hsb files and the manifest are
    # accepted, after the SHA-256 GitHub publishes for the download matches. Returns @{Success;Message;Changed}.
    # 5.27.6: installed into YUMRAM's own threat-db folder (YUMRAM's scanner).
    $dest=Get-YumThreatDbFolder
    try{
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r=$null; $a=$null; $sha=''
        try{ $r=Invoke-RestMethod -Uri $script:YumThreatDbApi -Headers @{'User-Agent'='YUMRAM-PC-care';'Accept'='application/vnd.github+json'} -TimeoutSec 30 }catch{ $r=$null }
        if($null -ne $r){
            try{ [void](Update-YumBadExtensionList -Release $r) }catch{}   # 5.27.8: same release, its own small file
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
        }
        if(-not $sha){ return [pscustomobject]@{Success=$false;Changed=$false;Message='GitHub gave no SHA-256 for the threat database, so it was not installed.'} }
        $st=Get-YumClamAvState; $have=''; try{ if($st -and $st.PSObject.Properties['ThreatDbSha']){ $have=[string]$st.ThreatDbSha } }catch{}
        $info=Get-YumThreatDbInfo
        if($have -eq $sha -and $null -ne $info){ return [pscustomobject]@{Success=$true;Changed=$false;Message=('YUMRAM threat database is current ({0} rule files).' -f $info.RuleFiles)} }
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
        $info=Get-YumThreatDbInfo
        return [pscustomobject]@{Success=$true;Changed=$true;Message=('YUMRAM threat database {0}: {1} rule files{2}.' -f $info.Version,$info.RuleFiles,$(if([int]$info.Hashes){', {0:N0} malware hashes' -f [int]$info.Hashes}else{''}))}
    }catch{ return [pscustomobject]@{Success=$false;Changed=$false;Message=('YUMRAM threat database not updated: {0}' -f $_.Exception.Message)} }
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
    try{ foreach($pp in @([Diagnostics.Process]::GetProcesses())){ try{ & $put $pp.MainModule.FileName }catch{} finally{ $pp.Dispose() } } }catch{}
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
        try{ Write-YumLog ('Quarantine: moved {0} ({1}) to quarantine.' -f $Path,$Threat) }catch{}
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
