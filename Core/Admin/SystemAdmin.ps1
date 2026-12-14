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
#   Hosts          ad and tracker blocking on or off (Mode): YUMRAM's block in the hosts file, lists from fixed addresses.
#
# What it trusts, and how:
#   - Every parameter is text and is checked here again; YUMRAM's own checks before Windows asked do not count.
#   - It writes only into admin-only folders it secures first (ProgramData\YUMRAM, Results and Work: owned by
#     Administrators, explicit non-inherited rights; Users may read results). A folder made there by someone else
#     first is taken over and links in it are removed - never followed. Nothing is written into your TEMP or profile.
#   - System tools come from Windows' own folders, never from PATH or environment variables.
#   - The result goes to Results\result-<id>.json (id: 32 hex characters) and is read by YUMRAM as you.
param([string]$Action,[string]$Ids,[string]$Entries,[string]$Index,[string]$Servers,[string]$Mode,[string]$ResultId)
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
    # 5.28.9 (H, CEO): why not in plain words with what to do - never Windows' own error text, which goes to
    # $script:SysRestoreError (the result's RestorePointError, written to YUMRAM's log).
    $script:SysRestoreError=''
    $undo=' If the new driver causes trouble, open Device Manager, pick the device and choose Roll Back Driver.'
    try{
        $before=@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        Checkpoint-Computer -Description 'YUMRAM: before a driver update' -RestorePointType DEVICE_DRIVER_INSTALL -ErrorAction Stop -WarningAction SilentlyContinue
        if(@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count -gt $before){ return 'Restore point made first.' }
        return 'Windows skipped the restore point (it makes at most one a day) - the latest one is the safety net.'
    }catch{
        $script:SysRestoreError=[string]$_.Exception.Message
        if($_.Exception.Message -match '(?i)disabled|service|turned off'){ return ('No restore point: System Restore is off on this PC.'+$undo) }
        return ('No restore point this time: Windows could not make one.'+$undo)
    }
}

function Invoke-SysWindowsUpdate {
    $res=[ordered]@{Done=0;Failed=0;Reboot=$false;Message='';RestorePoint='';RestorePointError=''}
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
            $res.RestorePoint=Get-SysRestorePoint; $res.RestorePointError=[string]$script:SysRestoreError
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
            # 5.28.5: wait for winget only (not for an app its installer reopens), at most 30 minutes per program.
            $p=Start-Process -FilePath $w -ArgumentList $wa -WindowStyle Hidden -PassThru -RedirectStandardOutput $out; $null=$p.Handle
            if(-not $p.WaitForExit(30*60*1000)){ try{ $p.Kill() }catch{}; $res+=[pscustomobject]@{Id=$id;Code=-1;InstallerCode=0;Message='No answer after 30 minutes, so YUMRAM stopped waiting.'}; continue }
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

# ------------------------------------------------------------------ 5.28.4: ad and tracker blocking (hosts file)
# Downloads two well-known block lists from fixed addresses (only here, never an address passed in), keeps only lines
# that send a valid domain name to 0.0.0.0 (nowhere) - never a redirect to another address - skips sites Windows,
# updates, YUMRAM and its VPN need, and writes them between YUMRAM's markers in the hosts file. Everything else in
# the file stays byte for byte. The hosts file as it was before YUMRAM's first change is kept in Work.
$script:SysHostsStart='# >>> YUMRAM ad and tracker blocking - start'
$script:SysHostsEnd='# <<< YUMRAM ad and tracker blocking - end'
$script:SysHostsSources=@(
    @{Name='Peter Lowe''s ad and tracking server list (pgl.yoyo.org)';Url='https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=0&mimetype=plaintext'}
    @{Name='AdAway default blocklist (adaway.org, CC BY 3.0)';Url='https://adaway.org/hosts.txt'}
)
$script:SysHostsNever='(?i)(^|\.)(microsoft\.com|windows\.com|windows\.net|windowsupdate\.com|msftconnecttest\.com|msftncsi\.com|microsoftonline\.com|live\.com|office\.com|office\.net|skype\.com|xbox\.com|xboxlive\.com|bing\.com|msn\.com|github\.com|githubusercontent\.com|githubassets\.com|github\.io|cloudflare\.com|cloudflareclient\.com|cloudflare-dns\.com|one\.one\.one\.one|protonvpn\.com|proton\.me|wireguard\.com|yoyo\.org|adaway\.org|digicert\.com|letsencrypt\.org|sectigo\.com|globalsign\.com|verisign\.com|virustotal\.com|abuse\.ch)$'

function Get-SysHostsDomains {
    # Valid domain names sent to 0.0.0.0 / 127.0.0.1 in hosts-format lists, lower case, sorted, never-block list removed.
    param([string[]]$Texts)
    $set=New-Object 'System.Collections.Generic.HashSet[string]'
    foreach($t in @($Texts)){
        foreach($m in [regex]::Matches([string]$t,'(?m)^[ \t]*(?:0\.0\.0\.0|127\.0\.0\.1)[ \t]+([^\s#]+)')){
            $d=$m.Groups[1].Value.ToLowerInvariant().TrimEnd('.')
            if($d.Length -gt 253 -or $d -notmatch '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9-]{1,59})$'){ continue }
            if($d -match '^(localhost|localhost\.localdomain|local|broadcasthost|ip6-[a-z]+)$' -or $d -match $script:SysHostsNever){ continue }
            [void]$set.Add($d)
        }
    }
    $list=New-Object 'System.Collections.Generic.List[string]' (,$set); $list.Sort([StringComparer]::Ordinal)
    return $list.ToArray()
}

function Remove-SysHostsBlock {
    # The hosts text without YUMRAM's block: exactly the block's own lines are cut and every other byte stays as it
    # was (your blank lines, line endings and anything after the block too). A block whose end line is missing stops
    # at the first line that is not one of its own (0.0.0.0 entries and comments), so nothing of yours is removed.
    param([string]$Text)
    $t=[string]$Text; if(-not $t.Contains($script:SysHostsStart)){ return $t }
    $sb=New-Object System.Text.StringBuilder; $pos=0; $skip=$false
    while($pos -lt $t.Length){
        $nl=$t.IndexOf([char]10,$pos); $end=$(if($nl -lt 0){$t.Length}else{$nl+1})
        $raw=$t.Substring($pos,$end-$pos); $l=$raw.TrimEnd([char]13,[char]10); $pos=$end
        if(-not $skip -and $l.StartsWith($script:SysHostsStart)){ $skip=$true; continue }
        if($skip){
            if($l.StartsWith($script:SysHostsEnd)){ $skip=$false; continue }
            if($l -match '^(0\.0\.0\.0[ \t]+\S+|#.*)$'){ continue }
            $skip=$false
        }
        [void]$sb.Append($raw)
    }
    return $sb.ToString()
}
function Add-SysHostsBlock {
    param([string]$Text,[string[]]$Domains,[string[]]$Sources,[datetime]$When=(Get-Date))
    $sb=New-Object System.Text.StringBuilder
    # Your text stays exactly as it is, so Turn off gives it back byte for byte; only a missing last line break is added.
    $base=Remove-SysHostsBlock -Text $Text
    if($base.Length -gt 0 -and -not $base.EndsWith("`n")){ $base+="`r`n" }
    [void]$sb.Append($base)
    [void]$sb.Append($script:SysHostsStart).Append("`r`n")
    [void]$sb.Append(('# Added by YUMRAM on {0:yyyy-MM-dd} ({1} sites). Turn it off in YUMRAM (VPN page), or delete everything' -f $When,@($Domains).Count)).Append("`r`n")
    [void]$sb.Append('# from the "start" line to the "end" line.').Append("`r`n")
    foreach($s in @($Sources)){ [void]$sb.Append('# List: ').Append($s).Append("`r`n") }
    foreach($d in @($Domains)){ [void]$sb.Append('0.0.0.0 ').Append($d).Append("`r`n") }
    [void]$sb.Append($script:SysHostsEnd).Append("`r`n")
    return $sb.ToString()
}

function Invoke-SysHosts {
    $r=[ordered]@{Ok=$false;Message='';Count=0;Sources=@()}
    try{
        if($Mode -notin 'on','off'){ throw 'Not a mode.' }
        $path=Join-Path ([Environment]::SystemDirectory) 'drivers\etc\hosts'
        $enc=[Text.Encoding]::GetEncoding(28591)   # byte for byte: everything outside YUMRAM's block stays exactly as it was
        $text=''; if([IO.File]::Exists($path)){
            if(([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0){ throw 'The hosts file is a link - YUMRAM does not change it.' }
            $text=$enc.GetString([IO.File]::ReadAllBytes($path))
        }
        if($Mode -eq 'on'){
            [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
            $texts=New-Object System.Collections.Generic.List[string]; $used=New-Object System.Collections.Generic.List[string]
            foreach($s in $script:SysHostsSources){
                try{
                    $resp=Invoke-WebRequest -Uri $s.Url -UseBasicParsing -TimeoutSec 60 -MaximumRedirection 2 -UserAgent 'YUMRAM' -ErrorAction Stop
                    $body=[string]$resp.Content
                    if($body.Length -gt 8MB){ continue }
                    if(@(Get-SysHostsDomains -Texts @($body)).Count -ge 500){ $texts.Add($body); $used.Add($s.Name) }
                }catch{}
            }
            $domains=@(Get-SysHostsDomains -Texts $texts.ToArray())
            if($domains.Count -lt 1000){ throw 'The block lists could not be downloaded. Check the internet connection and try again.' }
            $new=Add-SysHostsBlock -Text $text -Domains $domains -Sources $used.ToArray()
            $r.Count=$domains.Count; $r.Sources=$used.ToArray()
        } else {
            $new=Remove-SysHostsBlock -Text $text
            if($new -eq $text){ $r.Ok=$true; return $r }
        }
        $backup=Join-Path $script:SysWork 'hosts.before-yumram'
        if([IO.File]::Exists($path) -and -not [IO.File]::Exists($backup)){ Write-SysFile -Path $backup -Bytes ([IO.File]::ReadAllBytes($path)) }
        if([IO.File]::Exists($path) -and ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReadOnly)){ throw 'The hosts file is locked (read-only) - another program protects it. YUMRAM leaves it alone.' }
        [IO.File]::WriteAllBytes($path,$enc.GetBytes($new))   # in place: the file keeps its owner and permissions
        try{ Clear-DnsClientCache -ErrorAction Stop }catch{}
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
        'Hosts'         { Invoke-SysHosts }
        default         { exit 2 }
    }
    try{
        $json=$(if($Action -eq 'Winget'){ ConvertTo-Json -InputObject @($out) -Depth 3 }else{ ConvertTo-Json -InputObject ([pscustomobject]$out) -Depth 3 })
        Write-SysFile -Path (Join-Path $script:SysResults ('result-'+$ResultId+'.json')) -Bytes ((New-Object Text.UTF8Encoding $false).GetBytes($json))
        foreach($o in [IO.Directory]::GetFiles($script:SysResults,'result-*.json')){ try{ if(([datetime]::UtcNow-[IO.File]::GetLastWriteTimeUtc($o)).TotalHours -gt 1){ [IO.File]::Delete($o) } }catch{} }
    }catch{ exit 5 }
    exit 0
}
