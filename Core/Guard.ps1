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
#     double extension (T1036.007), or a file whose SHA-256 is in YUMRAM's MalwareBazaar list. Signed programs and
#     everything in Program Files / Windows are skipped, so installers and normal apps never trigger it.
#   - Cheap: one process list every 3 s; a signature check only for new programs in those places, cached per file.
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
    # SHA-256 list from YUMRAM's own threat rules (yumram_malwarebazaar.hsb), reloaded when the file changes.
    try{
        $f=Join-Path $script:Yum.ConfigDirectory 'threat-db\yumram_malwarebazaar.hsb'   # 5.27.6: own folder
        if(-not [IO.File]::Exists($f)){ $f=Join-Path $script:Yum.ConfigDirectory 'clamav\database\yumram_malwarebazaar.hsb' }
        if(-not [IO.File]::Exists($f)){ return $null }
        $stamp=[string](New-Object IO.FileInfo $f).LastWriteTimeUtc.Ticks
        if($stamp -ne [string]$script:Yum.GuardHashStamp -or $null -eq $script:Yum.GuardHashSet){
            $set=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach($l in [IO.File]::ReadLines($f)){ $i=$l.IndexOf(':'); if($i -eq 64){ [void]$set.Add($l.Substring(0,64)) } }
            $script:Yum.GuardHashSet=$set; $script:Yum.GuardHashStamp=$stamp
        }
        return $script:Yum.GuardHashSet
    }catch{ return $null }
}

function Test-YumGuardFile {
    # $null when the program looks fine; otherwise @{Severity;Why;Sha256;Source}. Cached per path+size+date.
    param([Parameter(Mandatory=$true)][string]$Path)
    $risk=Get-YumGuardRisk -Path $Path
    if(-not $risk){ return $null }
    $fi=New-Object IO.FileInfo $Path; if(-not $fi.Exists){ return $null }
    $key=('{0}|{1}|{2}' -f $Path.ToLowerInvariant(),$fi.Length,$fi.LastWriteTimeUtc.Ticks)
    if($script:Yum.GuardCache.ContainsKey($key)){ return $script:Yum.GuardCache[$key] }
    $res=$null
    $signed=$false; try{ $signed=((Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop).Status -eq 'Valid') }catch{}
    $sha=''; if($fi.Length -le 200MB){ try{ $sha=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{} }
    $allowed=@(); try{ $allowed=@($script:Yum.Config['GuardAllowed'] | Where-Object { $_ }) }catch{}
    $known=$false; $hs=Get-YumGuardMalwareHashes; if($sha -and $null -ne $hs){ $known=$hs.Contains($sha) }
    if($known){ $res=[pscustomobject]@{Severity='High';Why=('it matches a known malware sample (MalwareBazaar) and '+$risk);Sha256=$sha;Source=(Get-YumGuardDownloadSource -Path $Path)} }
    elseif(-not $signed -and -not ($sha -and $allowed -contains $sha)){
        $sev=if($risk -match 'double extension'){'High'}else{'Medium'}
        $res=[pscustomobject]@{Severity=$sev;Why=('it is not signed by its maker and '+$risk);Sha256=$sha;Source=(Get-YumGuardDownloadSource -Path $Path)}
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
