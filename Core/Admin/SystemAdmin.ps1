#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
#
# YUMRAM's administrator helper for system changes (5.28.4, GitHub #16). Before this, each feature wrote its own small
# script to TEMP and ran it as administrator - a folder every program running as you can change, so a script swapped
# while Windows' prompt was open would have run as administrator. Now this fixed file is the only code those features
# run as administrator. YUMRAM starts it through Start-YumVerifiedAdminScript (Core\Elevation.ps1): the administrator
# PowerShell reads this file once, checks its SHA-256 against the hash YUMRAM took before Windows asked, and runs
# exactly the bytes it checked.
#
# What it does (Action):
#   WindowsUpdate  install exactly the Windows updates with these IDs (GUIDs).
#   Winget         update / install exactly these WinGet packages: "id;source;version;mode" entries, all checked here.
#                  Only WinGet itself is run - from Windows' own App Installer folder, with Microsoft's valid signature.
#                  A program path passed in is never used.
#   Defender       turn Microsoft Defender protections on or back (PUA, network protection, attack surface rules):
#                  "key;value;guid" entries, checked against the known settings and values here.
#   Dns            set (or reset) the DNS servers of one network adapter (IP addresses only), then clear the cache.
#
# What it trusts, and how:
#   - Every parameter is text and is checked here again; YUMRAM's own checks before Windows asked do not count.
#   - It writes only into admin-only folders it secures first (ProgramData\YUMRAM, Results and Work: owned by
#     Administrators, explicit non-inherited rights; Users may read results). A folder made there by someone else
#     first is taken over and links in it are removed - never followed. Nothing is written into your TEMP or profile.
#   - System tools come from Windows' own folders, never from PATH or environment variables.
#   - The result goes to Results\result-<id>.json (id: 32 hex characters) and is read by YUMRAM as you.
param([string]$Action,[string]$Ids,[string]$Entries,[string]$Index,[string]$Servers,[string]$ResultId)
$ErrorActionPreference='Stop'

$script:SysAdminSids=@('S-1-5-18','S-1-5-32-544')
$script:SysBase=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM'
$script:SysResults=Join-Path $script:SysBase 'Results'
$script:SysWork=Join-Path $script:SysBase 'Work'

# ------------------------------------------------------------------ admin-only folders
function Test-SysReparse { param([string]$Path) return (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) }

function Get-SysItemProblem {
    param([string]$Path,[bool]$IsDir,[switch]$UsersRead)
    $acl=if($IsDir){ [IO.Directory]::GetAccessControl($Path) }else{ [IO.File]::GetAccessControl($Path) }
    if([string]$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $script:SysAdminSids){ return 'not owned by administrators' }
    foreach($r in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
        $sid=[string]$r.IdentityReference.Value
        if($sid -in $script:SysAdminSids -or $r.AccessControlType -ne 'Allow'){ continue }
        if($sid -eq 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'){ continue }   # TrustedInstaller
        if($UsersRead -and $sid -eq 'S-1-5-32-545' -and ([int]$r.FileSystemRights -band 0x500D0156) -eq 0){ continue }   # read only
        return ('{0} has access' -f $sid)
    }
    return ''
}

function Protect-SysFolder {
    # Makes $Path an admin-only folder and checks it (the same rules as Core\Admin\VpnAdmin.ps1). Throws when it cannot.
    param([string]$Path,[switch]$UsersRead)
    if([IO.File]::Exists($Path)){ [IO.File]::Delete($Path) }
    if([IO.Directory]::Exists($Path) -and (Test-SysReparse $Path)){ [IO.Directory]::Delete($Path,$false) }
    [void][IO.Directory]::CreateDirectory($Path)
    $ba=New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
    $inh=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'; $np=[Security.AccessControl.PropagationFlags]::None
    $ds=New-Object Security.AccessControl.DirectorySecurity
    $ds.SetOwner($ba); $ds.SetAccessRuleProtection($true,$false)
    foreach($s in 'S-1-5-18','S-1-5-32-544'){ $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier $s),'FullControl',$inh,$np,'Allow'))) }
    if($UsersRead){ $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'),'ReadAndExecute',$inh,$np,'Allow'))) }
    [IO.Directory]::SetAccessControl($Path,$ds)
    $stack=New-Object System.Collections.Stack; $stack.Push($Path)
    while($stack.Count){
        $d=[string]$stack.Pop()
        foreach($e in [IO.Directory]::GetFileSystemEntries($d)){
            $a=[IO.File]::GetAttributes($e); $isDir=(($a -band [IO.FileAttributes]::Directory) -ne 0)
            if($a -band [IO.FileAttributes]::ReparsePoint){ if($isDir){ [IO.Directory]::Delete($e,$false) }else{ [IO.File]::Delete($e) }; continue }
            if(Get-SysItemProblem -Path $e -IsDir $isDir -UsersRead:$UsersRead){
                $s=if($isDir){ New-Object Security.AccessControl.DirectorySecurity }else{ New-Object Security.AccessControl.FileSecurity }
                $s.SetOwner($ba); $s.SetAccessRuleProtection($false,$false)
                if($isDir){ [IO.Directory]::SetAccessControl($e,$s) }else{ [IO.File]::SetAccessControl($e,$s) }
                $pr=Get-SysItemProblem -Path $e -IsDir $isDir -UsersRead:$UsersRead
                if($pr){ throw ('{0} could not be secured: {1}' -f $e,$pr) }
            }
            if($isDir){ $stack.Push($e) }
        }
    }
    if(Test-SysReparse $Path){ throw ('{0} is a link.' -f $Path) }
    $acl=[IO.Directory]::GetAccessControl($Path)
    if([string]$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $script:SysAdminSids -or -not $acl.AreAccessRulesProtected){ throw ('{0} could not be made admin-only.' -f $Path) }
}

function Write-SysFile {
    param([string]$Path,[byte[]]$Bytes)
    $tmp=$Path+'.'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.new'
    $fs=New-Object IO.FileStream($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{ $fs.Write($Bytes,0,$Bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
    if([IO.File]::Exists($Path)){ [IO.File]::Delete($Path) }
    [IO.File]::Move($tmp,$Path)
}

# ------------------------------------------------------------------ checks
function Test-SysGuid { param([string]$T) return ($T -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') }
function Test-SysWingetId { param([string]$T) return ($T -match '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,127}$') }
function Test-SysWingetText { param([string]$T) return ($T -match '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,63}$') }

function Get-SysWinget {
    # WinGet from Windows' App Installer package (an admin-only folder), with Microsoft's valid signature. Never from
    # PATH: as administrator that would find the per-user alias in your profile.
    $apps=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsApps'
    $cand=@()
    try{ $cand+=@(Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop | Where-Object { $_.Publisher -match '(^|, )O=Microsoft Corporation(,|$)' } | Sort-Object Version -Descending | ForEach-Object { [string]$_.InstallLocation }) }catch{}
    try{ $cand+=@([IO.Directory]::GetDirectories($apps,'Microsoft.DesktopAppInstaller_*_8wekyb3d8bbwe') | Sort-Object -Descending) }catch{}
    foreach($d in $cand){
        if(-not $d -or -not $d.StartsWith($apps+'\',[StringComparison]::OrdinalIgnoreCase)){ continue }
        $w=Join-Path $d 'winget.exe'
        if(-not [IO.File]::Exists($w)){ continue }
        $sig=Get-AuthenticodeSignature -LiteralPath $w
        if($sig.Status -eq 'Valid' -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match '(^|, )O=Microsoft Corporation(,|$)'){ return $w }
    }
    return $null
}

# ------------------------------------------------------------------ actions
function Get-SysRestorePoint {
    # Returns a sentence for the user: made, skipped by Windows (one a day), or why not.
    try{
        $before=@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        Checkpoint-Computer -Description 'YUMRAM: before a driver update' -RestorePointType DEVICE_DRIVER_INSTALL -ErrorAction Stop -WarningAction SilentlyContinue
        if(@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count -gt $before){ return 'Restore point made first.' }
        return 'Windows skipped the restore point (it makes at most one a day) - the latest one is the safety net.'
    }catch{
        if($_.Exception.Message -match '(?i)disabled|service|turned off'){ return 'No restore point: System Restore is off on this PC.' }
        return ('No restore point: {0}' -f $_.Exception.Message)
    }
}

function Invoke-SysWindowsUpdate {
    $res=[ordered]@{Done=0;Failed=0;Reboot=$false;Message='';RestorePoint=''}
    $list=@(([string]$Ids -split ',') | Where-Object { Test-SysGuid $_ } | Select-Object -Unique)
    if(-not $list.Count){ $res.Message='No valid update to install.'; return $res }
    try{
        $s=New-Object -ComObject Microsoft.Update.Session; $s.ClientApplicationID='YUMRAM'
        $q=$s.CreateUpdateSearcher(); $q.Online=$true
        $coll=New-Object -ComObject Microsoft.Update.UpdateColl
        foreach($id in $list){ $r=$q.Search("UpdateID='$id'"); foreach($u in $r.Updates){ if(-not $u.EulaAccepted){ $u.AcceptEula() }; [void]$coll.Add($u) } }
        if($coll.Count -eq 0){ $res.Message='Windows Update no longer offers it (already installed?).' }
        else{
            # 5.28.4 (like IObit Driver Booster): a Windows restore point before a driver or firmware is installed, so a bad
            # driver can be undone with System Restore. Never blocks the install; Windows makes at most one a day.
            $res.RestorePoint=Get-SysRestorePoint
            $d=$s.CreateUpdateDownloader(); $d.Updates=$coll; [void]$d.Download()
            $i=$s.CreateUpdateInstaller(); $i.Updates=$coll; $r=$i.Install()
            for($k=0;$k -lt $coll.Count;$k++){ $c=$r.GetUpdateResult($k).ResultCode; if($c -eq 2 -or $c -eq 3){ $res.Done++ }else{ $res.Failed++ } }
            $res.Reboot=[bool]$r.RebootRequired
        }
    }catch{ $res.Message=$_.Exception.Message }
    return $res
}

function Invoke-SysWinget {
    $res=@()
    $w=Get-SysWinget
    foreach($entry in @(([string]$Ids -split ',') | Select-Object -First 100)){
        $part=@($entry -split ';'); $id=$part[0]; $src=$(if($part.Count -gt 1){$part[1]}else{''}); $ver=$(if($part.Count -gt 2){$part[2]}else{''}); $mode=$(if($part.Count -gt 3){$part[3]}else{''})
        if($part.Count -gt 4 -or $mode -notin '','install' -or -not (Test-SysWingetId $id) -or ($src -and -not (Test-SysWingetText $src)) -or ($ver -and -not (Test-SysWingetText $ver))){ continue }
        if(-not $w){ $res+=[pscustomobject]@{Id=$id;Code=-1;InstallerCode=0;Message='WinGet (App Installer from Microsoft) was not found.'}; continue }
        $wa=@($(if($mode -eq 'install'){'install'}else{'upgrade'}),'--id',$id,'--exact'); if($src){ $wa+=@('--source',$src) }; if($ver -and $mode -ne 'install'){ $wa+=@('--version',$ver) }
        $wa+=@('--silent','--accept-package-agreements','--accept-source-agreements','--disable-interactivity')
        $code=-1; $inst=0; $out=Join-Path $script:SysWork ('winget-{0}.txt' -f [guid]::NewGuid().ToString('N'))
        try{
            $p=Start-Process -FilePath $w -ArgumentList $wa -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput $out
            $code=$p.ExitCode; $m=[regex]::Match([IO.File]::ReadAllText($out),'(?i)exit code:\s*(-?\d+)'); if($m.Success){ $inst=[int]$m.Groups[1].Value }
        }catch{} finally{ try{ [IO.File]::Delete($out) }catch{} }
        $res+=[pscustomobject]@{Id=$id;Code=$code;InstallerCode=$inst}
    }
    return $res
}

$script:SysMpNames=@{0='Disabled';1='Enabled';2='AuditMode';6='Warn'}
function Invoke-SysDefender {
    $err=@()
    foreach($entry in @(([string]$Entries -split ',') | Select-Object -First 40)){
        $part=@($entry -split ';'); if($part.Count -ne 3){ $err+='An entry was not understood.'; continue }
        $key=$part[0]; $v=0; if(-not [int]::TryParse($part[1],[ref]$v)){ $err+=('{0}: not a value' -f $key); continue }; $g=$part[2]
        try{
            switch($key){
                'pua'     { if(-not $script:SysMpNames.ContainsKey($v)){ throw 'not a value' }; Set-MpPreference -PUAProtection $script:SysMpNames[$v] -ErrorAction Stop }
                'netprot' { if(-not $script:SysMpNames.ContainsKey($v)){ throw 'not a value' }; Set-MpPreference -EnableNetworkProtection $script:SysMpNames[$v] -ErrorAction Stop }
                default {
                    if($key -notmatch '^asr-[a-z0-9]{1,24}$' -or -not (Test-SysGuid $g)){ throw 'not a known setting' }
                    if($v -lt 0){ Remove-MpPreference -AttackSurfaceReductionRules_Ids $g -ErrorAction Stop }
                    elseif($script:SysMpNames.ContainsKey($v)){ Add-MpPreference -AttackSurfaceReductionRules_Ids $g -AttackSurfaceReductionRules_Actions $script:SysMpNames[$v] -ErrorAction Stop }
                    else{ throw 'not a value' }
                }
            }
        }catch{ $err+=('{0}: {1}' -f $key,$_.Exception.Message) }
    }
    return [ordered]@{Ok=($err.Count -eq 0);Errors=@($err)}
}

function Invoke-SysDns {
    $r=[ordered]@{Ok=$false;Message=''}
    try{
        $ix=0; if(-not [int]::TryParse([string]$Index,[ref]$ix) -or $ix -lt 1){ throw 'Not a network adapter.' }
        if($Servers -eq 'reset'){ Set-DnsClientServerAddress -InterfaceIndex $ix -ResetServerAddresses -ErrorAction Stop }
        else{
            $list=@(([string]$Servers -split ',') | Select-Object -First 4 | Where-Object { $ip=$null; [System.Net.IPAddress]::TryParse($_,[ref]$ip) -and $ip.ToString() -eq $_ })
            if(-not $list.Count){ throw 'No valid DNS server.' }
            Set-DnsClientServerAddress -InterfaceIndex $ix -ServerAddresses $list -ErrorAction Stop
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        $r.Ok=$true
    }catch{ $r.Message=$_.Exception.Message }
    return $r
}

# ------------------------------------------------------------------ run (only when started with an action)
if($Action){
    if($ResultId -cnotmatch '^[0-9a-f]{32}$'){ exit 3 }
    try{
        Protect-SysFolder -Path $script:SysBase -UsersRead
        Protect-SysFolder -Path $script:SysResults -UsersRead
        Protect-SysFolder -Path $script:SysWork
    }catch{ exit 4 }
    $out=switch($Action){
        'WindowsUpdate' { Invoke-SysWindowsUpdate }
        'Winget'        { ,@(Invoke-SysWinget) }
        'Defender'      { Invoke-SysDefender }
        'Dns'           { Invoke-SysDns }
        default         { exit 2 }
    }
    try{
        $json=$(if($Action -eq 'Winget'){ ConvertTo-Json -InputObject @($out) -Depth 3 }else{ ConvertTo-Json -InputObject ([pscustomobject]$out) -Depth 3 })
        Write-SysFile -Path (Join-Path $script:SysResults ('result-'+$ResultId+'.json')) -Bytes ((New-Object Text.UTF8Encoding $false).GetBytes($json))
        foreach($o in [IO.Directory]::GetFiles($script:SysResults,'result-*.json')){ try{ if(([datetime]::UtcNow-[IO.File]::GetLastWriteTimeUtc($o)).TotalHours -gt 1){ [IO.File]::Delete($o) } }catch{} }
    }catch{ exit 5 }
    exit 0
}
