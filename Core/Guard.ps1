#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.5: YUMRAM Guard - checks every program as it starts.
#
# Why it works this way (research, December 2026):
#   - Blocking a program BEFORE it runs needs a kernel driver that Microsoft only signs for antivirus makers in its
#     Virus Initiative (MVI). So Guard is user-mode, like the open-source YAMAGoya / Rustinel watchers: it sees a new
#     program within ~3 seconds, checks it, and offers to stop and quarantine it. Defender keeps blocking in real time.
#   - What gets flagged: an UNSIGNED program running from a place malware drops itself (Downloads, Temp, Public,
#     the Recycle Bin, the top of ProgramData or AppData\Roaming - MITRE ATT&CK T1204 / T1036), a "document.pdf.exe"
#     double extension (T1036.007), or (5.27.8) ANY program outside the Windows folder whose SHA-256 or MD5 is one of
#     YUMRAM's ~135,000 known-malware fingerprints. Apart from a fingerprint match, signed programs and everything in
#     Program Files are never flagged, so installers and normal apps don't trigger it.
#   - Cheap: one process list every 3 s; each new program file is hashed once (cached per file), and the signature
#     check runs only for programs in those places.
#   - Quiet while a game runs; programs started meanwhile are checked when the game closes.
#   - Nothing leaves the PC. Nothing is stopped or moved without your click.

function Get-YumGuardRisk {
    # Why a program's location is suspicious ('' = it is not). Pure text check (tests use it).
    param([string]$Path)
    if([string]::IsNullOrWhiteSpace($Path)){ return '' }
    $name=[IO.Path]::GetFileName($Path)
    if($name -match '(?i)\.(pdf|docx?|xlsx?|pptx?|txt|rtf|jpe?g|png|gif|mp3|mp4|mov|avi|zip|rar)\s*\.(exe|scr|com|pif)$'){ return 'its name pretends to be a document or picture (double extension)' }
    if($name -notmatch '(?i)\.(exe|scr|com|pif)$'){ return '' }   # installers' .tmp helpers are not flagged
    if($Path -match '(?i)\\AppData\\Local\\Temp\\|\\Windows\\Temp\\'){ return 'it runs from a temporary folder' }
    if($Path -match '(?i)\\Downloads\\'){ return 'it runs from your Downloads folder' }
    if($Path -match '(?i)\\Users\\Public\\'){ return 'it runs from the shared Public folder' }
    if($Path -match '(?i)\\\$Recycle\.Bin\\'){ return 'it runs from the Recycle Bin' }
    if($Path -match '(?i)^[A-Z]:\\ProgramData\\[^\\]+$'){ return 'it sits loose at the top of ProgramData' }
    if($Path -match '(?i)\\AppData\\Roaming\\[^\\]+$'){ return 'it sits loose at the top of AppData\Roaming' }
    return ''
}

function Get-YumGuardDownloadSource {
    # Where the browser says the file came from (Mark of the Web, Zone.Identifier stream). '' if unknown.
    param([string]$Path)
    try{
        $z=Get-Content -LiteralPath $Path -Stream 'Zone.Identifier' -ErrorAction Stop
        foreach($l in @($z)){ if($l -match '^HostUrl=(.+)$'){ $u=$Matches[1].Trim(); if($u -match '^https?://'){ return $u } } }
        foreach($l in @($z)){ if($l -match '^ZoneId=3'){ return 'the internet' } }
    }catch{}
    return ''
}

function Get-YumGuardMalwareHashes {
    # 5.27.8: every known-malware fingerprint YUMRAM has (all yumram_*.hsb in the threat database, ~135,000, plus
    # Core\Rules), reloaded when a file changes. Kept compact for the always-running worker: each SHA-256 (first 128
    # bits) or MD5 is stored as a Guid - 16 bytes instead of a 64-character string (~4 MB instead of ~25 MB).
    # Returns @{Sha256;Md5} (Dictionary[Guid,string] -> malware name) or $null when there is no list.
    try{
        $at=$script:Yum['GuardHashCheckedAt']
        if($null -ne $script:Yum.GuardHashSet -and $at -and ((Get-Date)-[datetime]$at).TotalSeconds -lt 60){ return $script:Yum.GuardHashSet }   # files looked at once a minute
        $script:Yum['GuardHashCheckedAt']=Get-Date
        $files=@()
        $db=Join-Path $script:Yum.ConfigDirectory 'threat-db'
        if([IO.Directory]::Exists($db)){ $files+=@(Get-ChildItem -LiteralPath $db -File -Filter 'yumram_*.hsb') }
        $own=Join-Path $PSScriptRoot 'Rules'
        if([IO.Directory]::Exists($own)){ $files+=@(Get-ChildItem -LiteralPath $own -File -Filter '*.hsb' -Recurse) }
        if(-not $files.Count){ return $null }
        $stamp=(@($files | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName,$_.Length,$_.LastWriteTimeUtc.Ticks }) -join ';')
        if($stamp -ne [string]$script:Yum.GuardHashStamp -or $null -eq $script:Yum.GuardHashSet){
            $s256=New-Object 'System.Collections.Generic.Dictionary[guid,string]'
            $md5=New-Object 'System.Collections.Generic.Dictionary[guid,string]'
            $names=New-Object 'System.Collections.Generic.Dictionary[string,string]'   # one copy of each name
            $g=[guid]::Empty
            foreach($f in $files){
                foreach($l in [IO.File]::ReadLines($f.FullName)){
                    $i=$l.IndexOf(':'); if($i -ne 64 -and $i -ne 32){ continue }
                    if(-not [guid]::TryParseExact($l.Substring(0,32),'N',[ref]$g)){ continue }
                    $n=''; $p=$l.Split(':'); if($p.Count -ge 3){ $n=$p[2] }
                    $nn=$null; if(-not $names.TryGetValue($n,[ref]$nn)){ $names[$n]=$n; $nn=$n }
                    if($i -eq 64){ $s256[$g]=$nn } else { $md5[$g]=$nn }
                }
            }
            $script:Yum.GuardHashSet=[pscustomobject]@{Sha256=$s256;Md5=$md5;Count=($s256.Count+$md5.Count)}; $script:Yum.GuardHashStamp=$stamp
        }
        return $script:Yum.GuardHashSet
    }catch{ return $null }
}

function Find-YumGuardKnownMalware {
    # The malware name when the file's SHA-256 or MD5 is a known-malware fingerprint, else $null.
    param([string]$Sha256,[string]$Md5)
    $hs=Get-YumGuardMalwareHashes; if($null -eq $hs){ return $null }
    $g=[guid]::Empty; $n=$null
    if($Sha256 -and $Sha256.Length -eq 64 -and [guid]::TryParseExact($Sha256.Substring(0,32),'N',[ref]$g) -and $hs.Sha256.TryGetValue($g,[ref]$n)){ return $(if($n){$n}else{'known malware'}) }
    if($Md5 -and $Md5.Length -eq 32 -and [guid]::TryParseExact($Md5,'N',[ref]$g) -and $hs.Md5.TryGetValue($g,[ref]$n)){ return $(if($n){$n}else{'known malware'}) }
    return $null
}

function Test-YumGuardFile {
    # $null when the program looks fine; otherwise @{Severity;Why;Sha256;Source}. Cached per path+size+date.
    # 5.27.8: EVERY new program outside the Windows folder is checked against YUMRAM's known-malware fingerprints (a
    # match is High wherever it runs); the signature check stays for programs in places malware drops itself.
    param([Parameter(Mandatory=$true)][string]$Path)
    $win=([string]$env:windir).TrimEnd('\')+'\'
    if($Path.StartsWith($win,[StringComparison]::OrdinalIgnoreCase)){ return $null }
    $risk=Get-YumGuardRisk -Path $Path
    $fi=New-Object IO.FileInfo $Path; if(-not $fi.Exists){ return $null }
    $key=('{0}|{1}|{2}' -f $Path.ToLowerInvariant(),$fi.Length,$fi.LastWriteTimeUtc.Ticks)
    if($script:Yum.GuardCache.ContainsKey($key)){ return $script:Yum.GuardCache[$key] }
    $res=$null
    $sha=''; $md5=''
    if($fi.Length -le 200MB){
        try{ $sha=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{}
        if((Get-YumGuardMalwareHashes) -and $sha){ try{ $md5=(Get-FileHash -LiteralPath $Path -Algorithm MD5 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{} }
    }
    $allowed=@(); try{ $allowed=@($script:Yum.Config['GuardAllowed'] | Where-Object { $_ }) }catch{}
    $known=Find-YumGuardKnownMalware -Sha256 $sha -Md5 $md5
    if($known){
        $where=$(if($risk){' and '+$risk}else{''})
        $res=[pscustomobject]@{Severity='High';Why=('it matches a known malware sample ({0}){1}' -f $known,$where);Sha256=$sha;Source=(Get-YumGuardDownloadSource -Path $Path)}
    }elseif($risk){
        $signed=$false; try{ $signed=((Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop).Status -eq 'Valid') }catch{}
        if(-not $signed -and -not ($sha -and $allowed -contains $sha)){
            $sev=if($risk -match 'double extension'){'High'}else{'Medium'}
            $res=[pscustomobject]@{Severity=$sev;Why=('it is not signed by its maker and '+$risk);Sha256=$sha;Source=(Get-YumGuardDownloadSource -Path $Path)}
        }
    }
    if($script:Yum.GuardCache.Count -gt 2000){ $script:Yum.GuardCache.Clear() }
    $script:Yum.GuardCache[$key]=$res
    return $res
}

function Add-YumGuardAlert {
    param([string]$Path,[string]$Name,[int]$ProcessId,$Verdict)
    $a=$script:Yum.GuardAlerts
    foreach($x in @($a.ToArray())){ if([string]$x.Path -eq $Path -and [string]$x.Sha256 -eq [string]$Verdict.Sha256){ $x.ProcessId=$ProcessId; $x.Time=Get-Date; return $x } }   # one line per file
    $alert=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Time=Get-Date;Path=$Path;Name=$Name;ProcessId=$ProcessId;Severity=[string]$Verdict.Severity;Why=[string]$Verdict.Why;Sha256=[string]$Verdict.Sha256;Source=[string]$Verdict.Source;Shown=$false}
    [void]$a.Add($alert)
    while($a.Count -gt 20){ $a.RemoveAt(0) }
    try{ Write-YumLog ('Guard: {0} (PID {1}) - {2}.' -f $Path,$ProcessId,$Verdict.Why) }catch{}
    return $alert
}

function Invoke-YumGuardTick {
    # Called by the controller worker every second; does its work every 3 s.
    if($script:Yum.Config['GuardEnabled'] -eq $false){ return }
    if(((Get-Date)-[datetime]$script:Yum.LastGuardTick).TotalSeconds -lt 3){ return }
    $script:Yum.LastGuardTick=Get-Date
    try{ if(Test-YumGameQuiet){ return } }catch{}
    $known=$script:Yum.GuardKnown; $first=($known.Count -eq 0)
    $now=@{}
    foreach($p in [Diagnostics.Process]::GetProcesses()){
        try{
            $id=$p.Id; $now[$id]=$true
            if($first -or $known.ContainsKey($id) -or $id -le 4){ continue }
            $path=$null; try{ $path=$p.MainModule.FileName }catch{}
            if(-not $path){ continue }
            $script:Yum.GuardChecked=[int]$script:Yum.GuardChecked+1
            $v=Test-YumGuardFile -Path $path
            if($null -ne $v){ [void](Add-YumGuardAlert -Path $path -Name ([IO.Path]::GetFileName($path)) -ProcessId $id -Verdict $v) }
        }catch{} finally{ $p.Dispose() }
    }
    $script:Yum.GuardKnown=$now
    # 5.28.3 (user: "threat scan is picking up the program it should never"): a warning whose program has stopped and
    # whose file is gone has nothing left to stop or quarantine (short-lived helpers in Temp, e.g. installers or YUMRAM's
    # own test builds) - it drops off the list by itself; the log keeps the record.
    $a=$script:Yum.GuardAlerts
    foreach($x in @($a.ToArray())){
        try{ if(-not $now.ContainsKey([int]$x.ProcessId) -and -not [IO.File]::Exists([string]$x.Path)){ $a.Remove($x); try{ Write-YumLog ('Guard: {0} ended and its file is gone - warning cleared.' -f $x.Path) }catch{} } }catch{}
    }
}

function Get-YumGuardAlerts { return @($script:Yum.GuardAlerts.ToArray()) }

function Remove-YumGuardAlert {
    param([string]$Id)
    $a=$script:Yum.GuardAlerts
    foreach($x in @($a.ToArray())){ if([string]$x.Id -eq $Id){ $a.Remove($x) } }
}

function Add-YumGuardAllowed {
    # "It's mine": this exact file (by SHA-256) is never flagged again; a changed file is checked again.
    param([string]$Sha256)
    if(-not $Sha256){ return }
    $list=@(); try{ $list=@($script:Yum.Config['GuardAllowed'] | Where-Object { $_ }) }catch{}
    if($list -notcontains $Sha256){ $script:Yum.Config['GuardAllowed']=@($list+$Sha256 | Select-Object -Last 200) }
    $script:Yum.GuardCache.Clear()
    try{ [void](Save-YumConfig) }catch{}
}
