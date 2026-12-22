#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
#
# YUMRAM's VPN administrator helper (5.28.4, GitHub #14). It adds or removes a VPN tunnel and is the only VPN code
# that runs as administrator. It is a fixed file shipped with YUMRAM - nothing is generated at run time - and YUMRAM
# starts it through Start-YumVerifiedAdminScript (Core\Elevation.ps1): the administrator PowerShell reads this file
# once, checks its SHA-256 against the hash YUMRAM took before Windows asked, and runs exactly the bytes it checked.
#
# What it trusts, and how:
#   - Every folder it writes is made admin-only first: owned by Administrators, explicit non-inherited rights (SYSTEM
#     and Administrators; Users may only read the status folder). Any user can create folders in ProgramData, so a
#     folder made by someone else first is taken over, links in it are removed (never followed) and files that
#     administrators do not own are deleted. The rights are read back before anything is written.
#   - The tunnel config arrives sealed for this Windows account (DPAPI with a one-time key in the parameters) with its
#     SHA-256. It is unsealed in memory, must match the hash and must pass the strict check below. Only then is it
#     written into the admin-only folder. The sealed file is never deleted from here: deleting a file in a folder the
#     user controls could be redirected, so YUMRAM (as the user) deletes it.
#   - YumTunnel.exe is built when YUMRAM is released (Tools\Build-VpnEngine.ps1) and is never compiled here. It is
#     copied into the admin-only folder and used only if its SHA-256 there matches. The old version is kept as
#     YumTunnel.previous.exe until the new one is in place.
#   - wireguard.dll (WireGuard's driver) and wireguard.exe (the WireGuard app) are used only with WireGuard LLC's valid
#     signature. The driver is downloaded only from download.wireguard.com into the admin-only folder and checked there.
#   - The tunnel service runs as LocalSystem, set explicitly. Creating the network adapter and the kill switch's
#     firewall filters needs it, and WireGuard's own tunnel services run the same way. Its program path, account and
#     rights are read back. This account may only query, start and stop it: no change, delete or permission rights.
#   - System tools are called by full path, and folders come from Windows (not from environment variables).
#   - The result goes to the admin-only status folder (users can read it) under a name made from a checked id.
param([string]$Action,[string]$Name,[string]$UserSid,[string]$Staging,[string]$StagingHash,[string]$Entropy,[string]$EngineFile,[string]$EngineHash,[string]$AllowLan,[string]$Exe,[string]$ResultId)
$ErrorActionPreference='Stop'

$script:VpnAdminSids=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
$script:VpnSys=[Environment]::SystemDirectory
$script:VpnBase=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM'
$script:VpnRoot=Join-Path $script:VpnBase 'Vpn'
$script:VpnStatus=Join-Path $script:VpnBase 'VpnStatus'
$script:VpnWgStore=Join-Path $script:VpnBase 'WireGuard'
$script:VpnWgNtIndex='https://download.wireguard.com/wireguard-nt/'
$script:VpnWgNtFallback='wireguard-nt-1.1.zip'

function Test-YumWgConfigText {
    # 5.28.4 (GitHub #14): the strict check of a WireGuard config. The SAME text is in Core\WireGuard.ps1 (checked before
    # Windows asks) and Core\Admin\VpnAdmin.ps1 (checked again as administrator, on the exact text that is installed);
    # Tests\VpnAdminSafetyTest.ps1 fails if they differ. Only the settings YUMRAM's engine and WireGuard for Windows both
    # understand are accepted, each with a valid value; anything else is refused. Returns the problems (none = usable).
    param([string]$Text)
    if([string]::IsNullOrEmpty($Text)){ return @('The config is empty.') }
    if($Text.Length -gt 65536){ return @('The config is too big for a WireGuard config (more than 64 KB).') }
    if($Text.IndexOf([char]0) -ge 0){ return @('The config holds binary data - it is not a WireGuard config.') }
    $p=New-Object 'System.Collections.Generic.List[string]'
    $keyRx='^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=$'
    $known=@{ interface=@('privatekey','listenport','address','dns','mtu'); peer=@('publickey','presharedkey','allowedips','endpoint','persistentkeepalive') }
    $ipOk={ param([string]$a) $ip=$null
        if($a -match '^\d{1,3}(\.\d{1,3}){3}$'){ return [Net.IPAddress]::TryParse($a,[ref]$ip) }
        if($a -match '^[0-9A-Fa-f:.]+$' -and $a.Contains(':')){ return [Net.IPAddress]::TryParse($a,[ref]$ip) }
        return $false }
    $cidrOk={ param([string]$a) if($a -notmatch '^([^/]+)(/(\d{1,3}))?$'){ return $false }; $h=$Matches[1]; $b=$Matches[3]
        if(-not (& $ipOk $h)){ return $false }; if(-not $b){ return $true }
        return ([int]$b -le $(if($h.Contains(':')){128}else{32})) }
    $sec=''; $ifaces=0; $peers=New-Object System.Collections.ArrayList; $cur=$null; $iface=@{}; $scripts=@()
    foreach($raw in ($Text -split "`r?`n")){
        $l=($raw -replace '#.*$','').Trim(); if(-not $l){ continue }
        if($l -match '^\[\s*([A-Za-z]+)\s*\]$'){
            $sec=$Matches[1].ToLowerInvariant()
            if($sec -eq 'interface'){ $ifaces++; $cur=$iface }
            elseif($sec -eq 'peer'){ $cur=@{}; [void]$peers.Add($cur) }
            else{ $p.Add(('[{0}] is not a WireGuard section.' -f $Matches[1])); $cur=$null }
            continue
        }
        if($l -notmatch '^([A-Za-z]+)\s*=\s*(.*)$'){ $p.Add(('Line not understood: {0}' -f ($l.Substring(0,[Math]::Min(30,$l.Length))))); continue }
        $name=$Matches[1]; $k=$name.ToLowerInvariant(); $v=$Matches[2].Trim()
        if($k -in 'preup','postup','predown','postdown'){ $scripts+=$name; continue }
        if($null -eq $cur -or -not $known.ContainsKey($sec)){ $p.Add(('{0} is outside [Interface] and [Peer].' -f $name)); continue }
        if($k -notin $known[$sec]){ $p.Add(('"{0}" is not a setting YUMRAM supports in [{1}], so the config is not used.' -f $name,$(if($sec -eq 'peer'){'Peer'}else{'Interface'}))); continue }
        if($cur.ContainsKey($k) -and $k -notin 'address','dns','allowedips'){ $p.Add(('{0} is in the same section twice.' -f $name)); continue }
        $cur[$k]=$true
        $bad=$false
        switch($k){
            { $_ -in 'privatekey','publickey','presharedkey' } { $bad=($v -cnotmatch $keyRx); if($k -eq 'privatekey'){ $iface['key']=-not $bad }; if($k -eq 'publickey'){ $cur['keyok']=-not $bad } }
            'listenport' { $bad=($v -notmatch '^\d{1,5}$' -or [int]$v -lt 1 -or [int]$v -gt 65535) }
            'mtu' { $bad=($v -notmatch '^\d{3,5}$' -or [int]$v -lt 576 -or [int]$v -gt 65535) }
            'persistentkeepalive' { $bad=($v -ne 'off' -and ($v -notmatch '^\d{1,5}$' -or [int]$v -gt 65535)) }
            { $_ -in 'address','allowedips' } { $items=@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }); $bad=(-not $items.Count -or @($items | Where-Object { -not (& $cidrOk $_) }).Count -gt 0) }
            'dns' { $items=@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }); $bad=(-not $items.Count -or @($items | Where-Object { -not (& $ipOk $_) -and $_ -notmatch '^[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?)*\.?$' }).Count -gt 0) }
            'endpoint' { if($v -match '^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?):(\d{1,5})$'){ $port=[int]$Matches[3]; $h=$Matches[1].Trim('[',']'); $bad=($port -lt 1 -or $port -gt 65535 -or ($Matches[1].StartsWith('[') -and -not (& $ipOk $h))) } else { $bad=$true } }
        }
        if($bad){ $p.Add(('{0} has a value YUMRAM cannot use.' -f $name)) }
    }
    if($ifaces -eq 0){ $p.Insert(0,'There is no [Interface] section - this is not a WireGuard config.') }
    elseif($ifaces -gt 1){ $p.Add('There is more than one [Interface] section.') }
    else{
        if(-not $iface['key']){ $p.Add('The private key is missing or damaged.') }
        if(-not $iface.ContainsKey('address')){ $p.Add('The [Interface] has no Address.') }
    }
    if($peers.Count -eq 0){ $p.Add('There is no [Peer] (server) in it.') }
    else{
        if(@($peers | Where-Object { -not $_['keyok'] }).Count){ $p.Add('The server''s public key is missing or damaged.') }
        if(-not @($peers | Where-Object { $_.ContainsKey('endpoint') }).Count){ $p.Add('The server address (Endpoint) is missing.') }
        if(@($peers | Where-Object { -not $_.ContainsKey('allowedips') }).Count){ $p.Add('A [Peer] has no AllowedIPs.') }
    }
    if($scripts.Count){ $p.Add(('It runs commands ({0}) - those would run with full system rights, so YUMRAM does not add configs with them.' -f (($scripts | Select-Object -Unique) -join ', '))) }
    return @($p | Select-Object -Unique)
}

function Test-VpnTunnelName { param([string]$N) return ($N -cmatch '^[A-Za-z0-9_=+.-]{1,32}$') }

function Get-VpnSha256 {
    param([byte[]]$Bytes)
    $s=[Security.Cryptography.SHA256]::Create(); try{ return [BitConverter]::ToString($s.ComputeHash($Bytes)).Replace('-','') } finally { $s.Dispose() }
}
function Get-VpnFileSha256 {
    param([string]$Path)
    $s=[Security.Cryptography.SHA256]::Create(); $f=[IO.File]::OpenRead($Path)
    try{ return [BitConverter]::ToString($s.ComputeHash($f)).Replace('-','') } finally { $f.Dispose(); $s.Dispose() }
}

function Test-VpnReparse { param([string]$Path) return (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) }

function Get-VpnOwnerSid {
    param([string]$Path,[switch]$File)
    $acl=if($File){ [IO.File]::GetAccessControl($Path,'Owner') }else{ [IO.Directory]::GetAccessControl($Path,'Owner') }
    return [string]$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
}

function Get-VpnFolderProblem {
    # '' when $Path is a real folder owned by administrators with explicit, non-inherited rights for SYSTEM and
    # Administrators only (plus Users reading, when -UsersRead). Otherwise what is wrong.
    param([string]$Path,[switch]$UsersRead)
    if(-not [IO.Directory]::Exists($Path)){ return ('{0} is missing.' -f $Path) }
    if(Test-VpnReparse $Path){ return ('{0} is a link.' -f $Path) }
    $acl=[IO.Directory]::GetAccessControl($Path)
    $o=[string]$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if($o -notin $script:VpnAdminSids){ return ('{0} is not owned by administrators.' -f $Path) }
    if(-not $acl.AreAccessRulesProtected){ return ('{0} still inherits rights.' -f $Path) }
    foreach($r in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
        $sid=[string]$r.IdentityReference.Value
        if($sid -in $script:VpnAdminSids){ continue }
        if($r.AccessControlType -ne 'Allow'){ continue }
        if($UsersRead -and $sid -eq 'S-1-5-32-545' -and ([int]$r.FileSystemRights -band 0x500D0156) -eq 0){ continue }   # read only (no write, delete, rights or owner change)
        return ('{0} gives {1} access.' -f $Path,$sid)
    }
    return ''
}

function Remove-VpnTree {
    # Deletes a folder's contents and the folder. Links are removed as links: what they point to is never touched.
    param([string]$Path)
    if(Test-VpnReparse $Path){ [IO.Directory]::Delete($Path,$false); return }
    foreach($e in [IO.Directory]::GetFileSystemEntries($Path)){
        $a=[IO.File]::GetAttributes($e)
        if($a -band [IO.FileAttributes]::Directory){ Remove-VpnTree -Path $e }
        else{ if($a -band [IO.FileAttributes]::ReadOnly){ [IO.File]::SetAttributes($e,[IO.FileAttributes]::Normal) }; [IO.File]::Delete($e) }
    }
    [IO.Directory]::Delete($Path,$false)
}

function Protect-VpnFolder {
    # Makes $Path an admin-only folder (see the top of this file) and checks it. Throws when it cannot.
    param([string]$Path,[switch]$UsersRead)
    if([IO.File]::Exists($Path)){ [IO.File]::Delete($Path) }   # a file (or file link) where the folder belongs
    if([IO.Directory]::Exists($Path) -and (Test-VpnReparse $Path)){ [IO.Directory]::Delete($Path,$false) }   # a link: removed, not followed
    [void][IO.Directory]::CreateDirectory($Path)
    $ba=New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
    $inh=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'; $np=[Security.AccessControl.PropagationFlags]::None
    $ds=New-Object Security.AccessControl.DirectorySecurity
    $ds.SetOwner($ba); $ds.SetAccessRuleProtection($true,$false)
    foreach($s in 'S-1-5-18','S-1-5-32-544'){ $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier $s),'FullControl',$inh,$np,'Allow'))) }
    if($UsersRead){ $ds.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'),'ReadAndExecute',$inh,$np,'Allow'))) }
    try{ [IO.Directory]::SetAccessControl($Path,$ds) }catch{ throw ('{0} was made by another program and could not be secured, so nothing was installed: {1}' -f $Path,$_.Exception.Message) }
    # What is already inside: links are removed (never followed). Anything not owned by administrators, or with
    # rights of its own for other accounts, is taken over: owned by Administrators with only the folder's rights.
    # (Nothing is deleted: a tunnel's settings from an earlier YUMRAM stay. Once the folder is locked no one else can
    # change them, YumTunnel.exe is re-checked by hash and the driver by signature, and this tunnel's files are rewritten.)
    $stack=New-Object System.Collections.Stack; $stack.Push($Path)
    while($stack.Count){
        $d=[string]$stack.Pop()
        foreach($e in [IO.Directory]::GetFileSystemEntries($d)){
            $a=[IO.File]::GetAttributes($e); $isDir=(($a -band [IO.FileAttributes]::Directory) -ne 0)
            if($a -band [IO.FileAttributes]::ReparsePoint){ if($isDir){ [IO.Directory]::Delete($e,$false) }else{ [IO.File]::Delete($e) }; continue }
            if(Get-VpnItemProblem -Path $e -IsDir $isDir -UsersRead:$UsersRead){
                $s=if($isDir){ New-Object Security.AccessControl.DirectorySecurity }else{ New-Object Security.AccessControl.FileSecurity }
                $s.SetOwner($ba); $s.SetAccessRuleProtection($false,$false)   # no rights of its own: only the folder's
                try{ if($isDir){ [IO.Directory]::SetAccessControl($e,$s) }else{ [IO.File]::SetAccessControl($e,$s) } }catch{ throw ('{0} was put there by another program and could not be secured, so nothing was installed.' -f $e) }
                $pr=Get-VpnItemProblem -Path $e -IsDir $isDir -UsersRead:$UsersRead
                if($pr){ throw ('{0} could not be secured, so nothing was installed: {1}' -f $e,$pr) }
            }
            if($isDir){ $stack.Push($e) }
        }
    }
    $pr=Get-VpnFolderProblem -Path $Path -UsersRead:$UsersRead
    if($pr){ throw ('The folder could not be made safe, so nothing was installed: {0}' -f $pr) }
}

function Get-VpnItemProblem {
    # '' when a file or folder inside an admin-only folder is owned by administrators and gives no other account
    # anything beyond (with -UsersRead) Users reading it.
    param([string]$Path,[bool]$IsDir,[switch]$UsersRead)
    $acl=if($IsDir){ [IO.Directory]::GetAccessControl($Path) }else{ [IO.File]::GetAccessControl($Path) }
    if([string]$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $script:VpnAdminSids){ return 'not owned by administrators' }
    foreach($r in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
        $sid=[string]$r.IdentityReference.Value
        if($sid -in $script:VpnAdminSids -or $r.AccessControlType -ne 'Allow'){ continue }
        if($UsersRead -and $sid -eq 'S-1-5-32-545' -and ([int]$r.FileSystemRights -band 0x500D0156) -eq 0){ continue }
        return ('{0} has access' -f $sid)
    }
    return ''
}

function Write-VpnFile {
    # Writes a file in an admin-only folder: a new file (so it is owned by administrators and gets the folder's
    # rights) moved over the old one.
    param([string]$Path,[byte[]]$Bytes)
    $tmp=$Path+'.'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.new'
    $fs=New-Object IO.FileStream($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{ $fs.Write($Bytes,0,$Bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
    if([IO.File]::Exists($Path)){ [IO.File]::Delete($Path) }
    [IO.File]::Move($tmp,$Path)
}

function Read-VpnStaging {
    # The config YUMRAM sealed for this Windows account: unsealed in memory, checked against the hash YUMRAM took.
    param([string]$Path,[string]$Hash,[string]$Entropy)
    Add-Type -AssemblyName System.Security
    if($Hash -notmatch '^[0-9A-Fa-f]{64}$' -or -not $Entropy){ throw 'The request to add a tunnel is incomplete.' }
    $fi=New-Object IO.FileInfo $Path
    if(-not $fi.Exists -or $fi.Length -gt 262144){ throw 'The tunnel settings to add were not found.' }
    $plain=$null
    try{ $plain=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String([IO.File]::ReadAllText($Path).Trim()),[Convert]::FromBase64String($Entropy),[Security.Cryptography.DataProtectionScope]::CurrentUser) }
    catch{ throw 'The tunnel settings could not be read (they were changed or are not YUMRAM''s), so nothing was added.' }
    try{
        if((Get-VpnSha256 -Bytes $plain) -ne $Hash.ToUpperInvariant()){ throw 'The tunnel settings changed after YUMRAM checked them, so nothing was added.' }
        return (New-Object Text.UTF8Encoding $false).GetString($plain)
    } finally { [Array]::Clear($plain,0,$plain.Length) }
}

function Test-VpnWireGuardSigned {
    # WireGuard LLC's valid signature: the certificate's name (CN) and organisation (O) are both exactly "WireGuard LLC".
    param([string]$Path)
    $s=Get-AuthenticodeSignature -LiteralPath $Path
    if($s.Status -ne 'Valid' -or -not $s.SignerCertificate){ return $false }
    $sub=[string]$s.SignerCertificate.Subject
    return ($s.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -ceq 'WireGuard LLC' -and $sub -cmatch '(^|, )O=WireGuard LLC(,|$)')
}

function Test-VpnWireGuardApp {
    # The WireGuard app YUMRAM may run as administrator: inside Program Files and signed by WireGuard LLC.
    param([string]$Path)
    if(-not $Path -or -not [IO.Path]::IsPathRooted($Path) -or -not [IO.File]::Exists($Path)){ return $false }
    $full=[IO.Path]::GetFullPath($Path)
    $ok=$false
    foreach($pf in @([Environment]::GetFolderPath('ProgramFiles'),[Environment]::GetFolderPath('ProgramFilesX86')) | Where-Object { $_ }){ if($full.StartsWith($pf.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ $ok=$true } }
    return ($ok -and $full -match '(?i)\\wireguard\.exe$' -and (Test-VpnWireGuardSigned -Path $full))
}

function Invoke-VpnTool {
    # Runs a Windows tool (by full path) with an argument string built here; returns @{Code;Output}.
    param([string]$File,[string]$Arguments,[int]$TimeoutSeconds=60)
    $psi=New-Object Diagnostics.ProcessStartInfo($File,$Arguments); $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $p=[Diagnostics.Process]::Start($psi)
    $o=$p.StandardOutput.ReadToEndAsync(); $e=$p.StandardError.ReadToEndAsync()
    if(-not $p.WaitForExit($TimeoutSeconds*1000)){ try{ $p.Kill() }catch{}; return [pscustomobject]@{Code=-1;Output='timed out'} }
    return [pscustomobject]@{Code=$p.ExitCode;Output=([string]$o.Result+[string]$e.Result)}
}
function Invoke-VpnSc { param([string]$Arguments) Invoke-VpnTool -File (Join-Path $script:VpnSys 'sc.exe') -Arguments $Arguments }

function Get-VpnServiceSddl {
    # The service's rights: SYSTEM and Administrators as Windows sets them, signed-in users may look, and this account
    # may query, start and stop it (CC LC RP WP LO CR RC) - never change, delete or re-permission it. The audit part
    # (S:) Windows had is kept. Pure text (tests use it).
    # 5.28.9 (GitHub #61): CR (user-defined control) was missing from the account's entry; the engine's "reconnect in
    # place" is control code 128, which needs it.
    # 5.28.9 (QA review of TODO 318): CR went to every signed-in user (IU) and service logon (SU) too, so any standard
    # account could send the tunnel its control codes (128 reconnect, 129 stop for an update). Only this account has it
    # now, as for YumTunnelUnblock (Get-VpnUnblockSddl). Existing tunnels get it on the next administrator step (adding a
    # tunnel, updating the engine).
    param([string]$Current,[string]$UserSid)
    $sacl=''; $i=([string]$Current).IndexOf('S:'); if($i -ge 0){ $sacl=$Current.Substring($i).Trim() }
    return ('D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWLORC;;;IU)(A;;CCLCSWLORC;;;SU)(A;;CCLCRPWPLOCRRC;;;{0}){1}' -f $UserSid,$sacl)
}

function Get-VpnControlProblem {
    # 5.28.9: '' when no one but SYSTEM, Administrators and this account may send the service its own control codes
    # (CR, SERVICE_USER_DEFINED_CONTROL 0x100). Pure text (tests use it).
    param([string]$Sddl,[string]$UserSid)
    $d=[string]$Sddl; $i=$d.IndexOf('S:'); if($i -ge 0){ $d=$d.Substring(0,$i) }
    try{ $raw=New-Object Security.AccessControl.RawSecurityDescriptor ($d) }catch{ return 'The rights could not be read.' }
    foreach($a in @($raw.DiscretionaryAcl)){
        if($a -isnot [Security.AccessControl.CommonAce] -or $a.AceQualifier -ne 'AccessAllowed'){ continue }
        $sid=[string]$a.SecurityIdentifier.Value
        if($sid -in $script:VpnAdminSids -or ($UserSid -and $sid -eq $UserSid)){ continue }
        # 5.28.9 (QA): GX too - for a service, GENERIC_EXECUTE includes SERVICE_USER_DEFINED_CONTROL.
        if(($a.AccessMask -band 0x30000100) -ne 0){ return ('{0} may send it control codes.' -f $sid) }   # CR, GA or GX
    }
    return ''
}

function Get-VpnSddlProblem {
    # '' when no one but SYSTEM, Administrators and TrustedInstaller may change, delete or re-permission the object.
    # Pure text (tests use it). Rights: DC 0x2, SD 0x10000, WD 0x40000, WO 0x80000, GA 0x10000000, GW 0x40000000.
    param([string]$Sddl)
    $d=$Sddl; $i=$d.IndexOf('S:'); if($i -ge 0){ $d=$d.Substring(0,$i) }
    try{ $raw=New-Object Security.AccessControl.RawSecurityDescriptor ($d) }catch{ return 'The rights could not be read.' }
    foreach($a in @($raw.DiscretionaryAcl)){
        if($a -isnot [Security.AccessControl.CommonAce] -or $a.AceQualifier -ne 'AccessAllowed'){ continue }
        $sid=[string]$a.SecurityIdentifier.Value
        if($sid -in $script:VpnAdminSids){ continue }
        if(($a.AccessMask -band 0x500D0002) -ne 0){ return ('{0} may change it.' -f $sid) }
    }
    return ''
}

function Set-VpnServiceAccess {
    param([string]$Service,[string]$UserSid)
    $cur=((Invoke-VpnSc ('sdshow "{0}"' -f $Service)).Output -split "`r?`n" | Where-Object { $_ -match '^D:' } | Select-Object -First 1)
    $want=Get-VpnServiceSddl -Current ([string]$cur) -UserSid $UserSid
    $r=Invoke-VpnSc ('sdset "{0}" "{1}"' -f $Service,$want)
    if($r.Code -ne 0){ throw ('Windows did not accept the tunnel service''s rights: {0}' -f $r.Output.Trim()) }
}

function Get-VpnServiceProblem {
    # Reads the service back: program path (when given), account, rights, and its registry key's rights.
    # -UserSid (5.28.9): also no one but this account (and SYSTEM, Administrators) may send it control codes.
    param([string]$Service,[string]$Image,[string]$UserSid='')
    $key='HKLM:\SYSTEM\CurrentControlSet\Services\'+$Service
    $reg=Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    if($null -eq $reg){ return 'The tunnel service is missing.' }
    if($Image -and ([string]$reg.ImagePath).Trim() -ne $Image){ return ('The tunnel service runs "{0}" instead of YUMRAM''s engine.' -f $reg.ImagePath) }
    if([string]$reg.ObjectName -ne 'LocalSystem'){ return ('The tunnel service runs as "{0}".' -f $reg.ObjectName) }
    $sd=((Invoke-VpnSc ('sdshow "{0}"' -f $Service)).Output -split "`r?`n" | Where-Object { $_ -match '^D:' } | Select-Object -First 1)
    $pr=Get-VpnSddlProblem -Sddl ([string]$sd); if($pr){ return ('The tunnel service''s rights are not safe: {0}' -f $pr) }
    if($UserSid){ $pr=Get-VpnControlProblem -Sddl ([string]$sd) -UserSid $UserSid; if($pr){ return ('The tunnel service''s rights are not safe: {0}' -f $pr) } }
    # 5.28.7: read through .NET. In Windows PowerShell 5.1 "Get-Acl -LiteralPath" says every registry key "does not
    # exist" - in 5.28.6 that stopped every tunnel from being added (after its config had been written).
    $rk=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services\'+$Service,$false)
    if($null -eq $rk){ return 'The tunnel service is missing.' }
    try{ $acl=$rk.GetAccessControl([Security.AccessControl.AccessControlSections]::Access) } finally { $rk.Close() }
    foreach($r in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
        $sid=[string]$r.IdentityReference.Value
        if($sid -in $script:VpnAdminSids -or $sid -in 'S-1-3-0','S-1-3-1' -or $r.AccessControlType -ne 'Allow'){ continue }
        if(([int]$r.RegistryRights -band 0x500D0006) -ne 0){ return ('{0} may change the tunnel service''s settings in the registry.' -f $sid) }
    }
    return ''
}

function Install-VpnDriver {
    # WireGuard LLC's signed wireguard.dll for this PC's processor, downloaded into the admin-only folder and checked there.
    $dll=Join-Path $script:VpnRoot 'wireguard.dll'
    if([IO.File]::Exists($dll) -and (Test-VpnWireGuardSigned -Path $dll)){ return }
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $zipName=$script:VpnWgNtFallback
    try{
        $list=(Invoke-WebRequest -UseBasicParsing -Uri $script:VpnWgNtIndex -TimeoutSec 30).Content
        $m=@([regex]::Matches($list,'wireguard-nt-(\d+(?:\.\d+)*)\.zip') | ForEach-Object { $_.Value } | Sort-Object { $v=($_ -replace '^wireguard-nt-|\.zip$',''); [version]($v+$(if($v -notmatch '\.'){'.0'}else{''})) } -Unique)
        if($m.Count){ $zipName=$m[-1] }
    }catch{}
    $tmp=Join-Path $script:VpnRoot ('download-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($tmp)
    try{
        $zip=Join-Path $tmp 'wgnt.zip'
        Invoke-WebRequest -UseBasicParsing -Uri ($script:VpnWgNtIndex+$zipName) -OutFile $zip -TimeoutSec 120
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,(Join-Path $tmp 'x'))
        $arch=[string](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name PROCESSOR_ARCHITECTURE).PROCESSOR_ARCHITECTURE
        $arch=switch($arch){ 'ARM64'{'arm64'} 'x86'{'x86'} default{'amd64'} }
        $cand=@(Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -Recurse -Filter wireguard.dll | Where-Object { $_.FullName -match ('\\'+$arch+'\\wireguard\.dll$') })
        if(-not $cand.Count){ throw ('The WireGuard driver download has no {0} version.' -f $arch) }
        if(-not (Test-VpnWireGuardSigned -Path $cand[0].FullName)){ throw 'The downloaded WireGuard driver is not signed by WireGuard LLC - not used.' }
        Write-VpnFile -Path $dll -Bytes ([IO.File]::ReadAllBytes($cand[0].FullName))
        if(-not (Test-VpnWireGuardSigned -Path $dll)){ [IO.File]::Delete($dll); throw 'The WireGuard driver did not keep WireGuard LLC''s signature - not used.' }
    } finally { try{ Remove-VpnTree -Path $tmp }catch{} }
}

function Install-VpnEngine {
    # YumTunnel.exe from the YUMRAM release, used only when its copy in the admin-only folder has the expected SHA-256.
    param([string]$Source,[string]$Hash)
    if($Hash -notmatch '^[0-9A-Fa-f]{64}$'){ throw 'The request to add a tunnel is incomplete.' }
    $Hash=$Hash.ToUpperInvariant()
    $exe=Join-Path $script:VpnRoot 'YumTunnel.exe'; $prev=Join-Path $script:VpnRoot 'YumTunnel.previous.exe'
    if(-not [IO.File]::Exists($exe) -and [IO.File]::Exists($prev)){ [IO.File]::Move($prev,$exe) }   # an update stopped half-way
    if([IO.File]::Exists($exe) -and (Get-VpnFileSha256 -Path $exe) -eq $Hash){ return }
    if(-not $Source -or -not [IO.File]::Exists($Source)){ throw 'YUMRAM''s VPN engine (Core\YumTunnel.exe) is missing. Reinstall YUMRAM.' }
    $new=Join-Path $script:VpnRoot ('YumTunnel-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.exe')
    Write-VpnFile -Path $new -Bytes ([IO.File]::ReadAllBytes($Source))
    if((Get-VpnFileSha256 -Path $new) -ne $Hash){ [IO.File]::Delete($new); throw 'YUMRAM''s VPN engine file changed after YUMRAM checked it, so it was not installed.' }
    $running=@(Get-Service -Name 'YumTunnel$*' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
    # 5.28.9 (GitHub #61): an engine that can keeps its block through the swap (Stop-VpnTunnelForUpdate).
    foreach($r in $running){ try{ Stop-VpnTunnelForUpdate -N $r.Name.Substring(10) }catch{ Stop-Service -Name $r.Name -Force -ErrorAction SilentlyContinue } }
    try{
        if([IO.File]::Exists($exe)){ if([IO.File]::Exists($prev)){ [IO.File]::Delete($prev) }; [IO.File]::Move($exe,$prev) }
        [IO.File]::Move($new,$exe)
    } catch {
        if(-not [IO.File]::Exists($exe) -and [IO.File]::Exists($prev)){ [IO.File]::Move($prev,$exe) }
        throw
    } finally {
        foreach($r in $running){ try{ Clear-VpnOffNote -N $r.Name.Substring(10) }catch{}; Start-Service -Name $r.Name -ErrorAction SilentlyContinue }
    }
    foreach($old in 'YumTunnel.sha256'){ $o=Join-Path $script:VpnRoot $old; if([IO.File]::Exists($o)){ [IO.File]::Delete($o) } }   # 5.28.3's source stamp
}

function Wait-VpnService {
    param([string]$Service,[int]$Seconds=10)
    for($i=0;$i -lt ($Seconds*4);$i++){ if(Get-Service -Name $Service -ErrorAction SilentlyContinue){ return $true }; Start-Sleep -Milliseconds 250 }
    return $false
}

function Add-VpnOwnTunnel {
    # YUMRAM's own engine: driver, engine, config, options, service (LocalSystem, start on demand), rights, connect.
    param([string]$Text)
    Protect-VpnFolder -Path $script:VpnRoot
    Install-VpnDriver
    Install-VpnEngine -Source $EngineFile -Hash $EngineHash
    $enc=New-Object Text.UTF8Encoding $false
    $bytes=$enc.GetBytes($Text)
    try{ Write-VpnFile -Path (Join-Path $script:VpnRoot ($Name+'.conf')) -Bytes $bytes } finally { [Array]::Clear($bytes,0,$bytes.Length) }
    $lan=$(if($AllowLan -eq 'false'){'false'}else{'true'})
    Write-VpnFile -Path (Join-Path $script:VpnRoot ($Name+'.options')) -Bytes ($enc.GetBytes(('AllowLan={0}' -f $lan)+"`r`nKillSwitch=true`r`n"))
    $svc='YumTunnel$'+$Name; $exe=Join-Path $script:VpnRoot 'YumTunnel.exe'
    $image=('"{0}" {1}' -f $exe,$Name); $bin=('"\"{0}\" {1}"' -f $exe,$Name)
    if(Get-Service -Name $svc -ErrorAction SilentlyContinue){ $r=Invoke-VpnSc ('config "{0}" type= own start= demand binPath= {1} obj= LocalSystem' -f $svc,$bin) }
    else{ $r=Invoke-VpnSc ('create "{0}" type= own start= demand binPath= {1} obj= LocalSystem DisplayName= "YUMRAM VPN tunnel ({2})"' -f $svc,$bin,$Name) }
    if($r.Code -ne 0){ throw ('Windows did not add the tunnel service: {0}' -f $r.Output.Trim()) }
    [void](Invoke-VpnSc ('description "{0}" "YUMRAM''s own WireGuard VPN tunnel with kill switch. Started and stopped from YUMRAM."' -f $svc))
    Set-VpnServiceAccess -Service $svc -UserSid $UserSid
    $pr=Get-VpnServiceProblem -Service $svc -Image $image -UserSid $UserSid; if($pr){ throw $pr }
    # 5.28.9 (GitHub #61): its own SID (the kill switch lets only this service through) and the unblock service.
    Set-VpnServiceSid -Service $svc
    Install-VpnUnblockService -Source $exe -Hash $EngineHash
    # Connect and wait for the engine's verdict. Connected = the server answered (after the handshake). A server
    # that stays silent is disconnected again: with the kill switch on it would leave the PC without internet.
    Clear-VpnOffNote -N $Name
    Restart-Service -Name $svc -Force -ErrorAction SilentlyContinue; if((Get-Service -Name $svc).Status -ne 'Running'){ Start-Service -Name $svc }
    $sf=Join-Path $script:VpnStatus ($Name+'.json'); $t0=(Get-Date).ToUniversalTime().AddSeconds(-2); $state=''
    for($i=0;$i -lt 60;$i++){
        Start-Sleep -Milliseconds 500
        try{ $j=Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json; if([datetime]::Parse([string]$j.Started).ToUniversalTime() -lt $t0){ continue }; $state=[string]$j.State; if($state -eq 'Connected'){ break }; if($state -eq 'Failed'){ throw ('The tunnel did not start: '+[string]$j.Error) } }
        catch{ if($_.Exception.Message -like 'The tunnel did not start*'){ throw } }
    }
    if($state -ne 'Connected'){ Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue; $state='NoAnswer' }   # added, but off
    return $state
}

function Add-VpnWireGuardTunnel {
    # The WireGuard app's engine: its documented /installtunnelservice, then on-demand start and this account's rights.
    param([string]$Text)
    if(-not (Test-VpnWireGuardApp -Path $Exe)){ throw 'The WireGuard app is not where Windows installs it or is not signed by WireGuard LLC, so YUMRAM did not use it.' }
    Protect-VpnFolder -Path $script:VpnWgStore
    $conf=Join-Path $script:VpnWgStore ($Name+'.conf')
    $bytes=(New-Object Text.UTF8Encoding $false).GetBytes($Text)
    try{ Write-VpnFile -Path $conf -Bytes $bytes } finally { [Array]::Clear($bytes,0,$bytes.Length) }
    $r=Invoke-VpnTool -File ([IO.Path]::GetFullPath($Exe)) -Arguments ('/installtunnelservice "{0}"' -f $conf) -TimeoutSeconds 60
    $svc='WireGuardTunnel$'+$Name
    if(-not (Wait-VpnService -Service $svc)){ throw ('WireGuard did not add the tunnel (exit code {0}).' -f $r.Code) }
    [void](Invoke-VpnSc ('config "{0}" start= demand' -f $svc))
    Set-VpnServiceAccess -Service $svc -UserSid $UserSid
    $pr=Get-VpnServiceProblem -Service $svc -Image '' -UserSid $UserSid; if($pr){ throw $pr }
    $img=[string](Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$svc)).ImagePath
    if($img -notlike ('"{0}"*' -f [IO.Path]::GetFullPath($Exe))){ throw ('The WireGuard tunnel service runs "{0}".' -f $img) }
    return 'Added'
}

function Invoke-VpnUnblock {
    # 5.28.9 (GitHub #61): removes tunnel $N's kill switch (its persistent firewall filters) with the installed engine,
    # "YumTunnel.exe --unblock <name>" - only that tunnel's, and only the engine in the admin-only folder. An engine from
    # before 5.28.9 does not know the command (exit 2) and left no persistent filters: nothing to do. '' = done.
    param([string]$N)
    if(-not (Test-VpnTunnelName $N)){ return 'The tunnel name has characters Windows does not allow.' }
    # 5.29.3 (Q-048, QA): with the engine gone (deleted, or taken away by a virus scanner) this said "done", the marker went,
    # and the PC stayed without internet. Now YumUnblock.exe, a copy of the same engine, does it, or a fresh copy of the
    # engine this YUMRAM ships (-EngineFile, checked by its SHA-256). While the marker is there, only a real "done" counts.
    $marker=Join-Path $script:VpnStatus ($N+'.session')
    $exes=@('YumTunnel.exe','YumUnblock.exe' | ForEach-Object { Join-Path $script:VpnRoot $_ } | Where-Object { [IO.File]::Exists($_) }); $made=''
    try{
        if(-not $exes.Count){
            if(-not [IO.File]::Exists($marker)){ return '' }
            Protect-VpnFolder -Path $script:VpnRoot
            $made=Join-Path $script:VpnRoot ('YumTunnel-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.exe')
            Copy-VpnEngineChecked -Source $EngineFile -Hash $EngineHash -To $made; $exes=@($made)
        }
        $pr=Get-VpnFolderProblem -Path $script:VpnRoot
        if($pr){ return ('The VPN''s internet block was not removed, because YUMRAM''s VPN folder is not safe: {0}' -f $pr) }
        $why=''
        foreach($exe in $exes){
            $pr=$(if(Test-VpnReparse $exe){ [IO.Path]::GetFileName($exe)+' is a link.' }else{ Get-VpnItemProblem -Path $exe -IsDir $false })
            if($pr){ $why=('The VPN''s internet block was not removed, because YUMRAM''s VPN folder is not safe: {0}' -f $pr); continue }
            $r=Invoke-VpnTool -File $exe -Arguments ('--unblock {0}' -f $N) -TimeoutSeconds 60
            if($r.Code -eq 0 -or ($r.Code -eq 2 -and -not [IO.File]::Exists($marker))){ return '' }
            $why=('The VPN''s internet block could not be removed: {0}' -f $(if($r.Code -eq 2){'this VPN engine is too old for it.'}else{([string]$r.Output).Trim()}))
        }
        return $why
    }catch{ return ('The VPN''s internet block could not be removed: {0}' -f $_.Exception.Message) }
    finally{ if($made -and [IO.File]::Exists($made)){ try{ [IO.File]::Delete($made) }catch{} } }
}

function Get-VpnBootId {
    # 5.28.9 (GitHub #61): Windows' start counter - it changes on every Windows start, Fast Startup too, not on sleep.
    try{ return [long](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -Name BootId -ErrorAction Stop).BootId }catch{ return -1 }
}

function Get-VpnTunnelEngine {
    # The engine build tunnel $N last ran on (its status "Engine"); "" when unknown.
    param([string]$N)
    try{ $j=[IO.File]::ReadAllText((Join-Path $script:VpnStatus ($N+'.json'))) | ConvertFrom-Json; if($j.PSObject.Properties['Engine']){ return [string]$j.Engine } }catch{}
    return ''
}

function Clear-VpnOffNote {
    # <name>.off (YumTunnelUnblock: "turned off") would make the next start stop at once; a start from here is wanted.
    param([string]$N)
    $f=Join-Path $script:VpnStatus ($N+'.off'); if([IO.File]::Exists($f)){ [IO.File]::Delete($f) }
}

function Stop-VpnTunnelForUpdate {
    # 5.28.9 (GitHub #61): stops tunnel $N's engine for an engine swap. Engine 5.28.9.1 and newer: <name>.protect of this
    # Windows start, then control 129 - it stops keeping its block (filters, marker, start with Windows) for the new
    # engine. An older engine (its block goes with it) or one that has not stopped after 20 s: a plain stop.
    param([string]$N)
    $svc='YumTunnel$'+$N; $keeps=$false
    try{ $keeps=([version](Get-VpnTunnelEngine -N $N) -ge [version]'5.28.9.1') }catch{}
    if($keeps){
        Write-VpnFile -Path (Join-Path $script:VpnStatus ($N+'.protect')) -Bytes ((New-Object Text.UTF8Encoding $false).GetBytes(('bootid={0}' -f (Get-VpnBootId))))
        [void](Invoke-VpnSc ('control "{0}" 129' -f $svc))
        for($i=0;$i -lt 80;$i++){ if([string](Get-Service -Name $svc).Status -eq 'Stopped'){ return }; Start-Sleep -Milliseconds 250 }
    }
    Stop-Service -Name $svc -Force
}

function Copy-VpnEngineChecked {
    # 5.28.9 (GitHub #61): the engine this YUMRAM ships, copied into the admin-only folder as $To and used only with the
    # expected SHA-256 (checked on the copy, after it was written).
    param([string]$Source,[string]$Hash,[string]$To)
    if($Hash -notmatch '^[0-9A-Fa-f]{64}$'){ throw 'The request to update the VPN is incomplete.' }
    if(-not $Source -or -not [IO.File]::Exists($Source)){ throw 'YUMRAM''s VPN engine (Core\YumTunnel.exe) is missing. Reinstall YUMRAM.' }
    Write-VpnFile -Path $To -Bytes ([IO.File]::ReadAllBytes($Source))
    if((Get-VpnFileSha256 -Path $To) -ne $Hash.ToUpperInvariant()){ [IO.File]::Delete($To); throw 'YUMRAM''s VPN engine file changed after YUMRAM checked it, so nothing was changed.' }
}

function Get-VpnUnblockSddl {
    # YumTunnelUnblock's rights: SYSTEM and Administrators as for the tunnel services, signed-in users may look, and this
    # account may only look at, start and stop it (LC RP WP RC). Pure text (tests use it).
    param([string]$UserSid)
    return ('D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWLORC;;;IU)(A;;CCLCSWLORC;;;SU)(A;;LCRPWPRC;;;{0})' -f $UserSid)
}

function Install-VpnUnblockService {
    # 5.28.9 (CEO, GitHub #61): "YumTunnelUnblock" - LocalSystem, start on demand, a copy of the engine run as
    # "--unblock-service" (it ignores start arguments). Its only job: remove YUMRAM's kill-switch filters of tunnels whose
    # service is stopped. This account may start it, so Turn VPN off and Disconnect never need a Windows prompt. Only a
    # user action starts it (and YUMRAM's own start once, for a block left from an earlier Windows start).
    param([string]$Source,[string]$Hash)
    if($UserSid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$'){ throw 'The request to update the VPN is incomplete.' }
    $svc='YumTunnelUnblock'; $exe=Join-Path $script:VpnRoot 'YumUnblock.exe'
    $have=$(if([IO.File]::Exists($exe)){ Get-VpnFileSha256 -Path $exe }else{ '' })
    if($have -ne $Hash.ToUpperInvariant()){
        if(Get-Service -Name $svc -ErrorAction SilentlyContinue){ Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue }
        $tmp=Join-Path $script:VpnRoot ('YumUnblock-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.exe')
        Copy-VpnEngineChecked -Source $Source -Hash $Hash -To $tmp
        if([IO.File]::Exists($exe)){ [IO.File]::Delete($exe) }
        [IO.File]::Move($tmp,$exe)
    }
    $image=('"{0}" --unblock-service' -f $exe); $bin=('"\"{0}\" --unblock-service"' -f $exe)
    if(Get-Service -Name $svc -ErrorAction SilentlyContinue){ $r=Invoke-VpnSc ('config "{0}" type= own start= demand binPath= {1} obj= LocalSystem' -f $svc,$bin) }
    else{ $r=Invoke-VpnSc ('create "{0}" type= own start= demand binPath= {1} obj= LocalSystem DisplayName= "YUMRAM VPN unblock"' -f $svc,$bin) }
    if($r.Code -ne 0){ throw ('Windows did not add the VPN unblock service: {0}' -f $r.Output.Trim()) }
    [void](Invoke-VpnSc ('description "{0}" "Removes YUMRAM''s VPN internet block of tunnels that are not running. Started when you turn the VPN off."' -f $svc))
    $r=Invoke-VpnSc ('sdset "{0}" "{1}"' -f $svc,(Get-VpnUnblockSddl -UserSid $UserSid))
    if($r.Code -ne 0){ throw ('Windows did not accept the VPN unblock service''s rights: {0}' -f $r.Output.Trim()) }
    $pr=Get-VpnServiceProblem -Service $svc -Image $image -UserSid $UserSid; if($pr){ throw $pr }
}

function Set-VpnServiceSid {
    # 5.28.9 (GitHub #61): the tunnel service gets its own SID (NT SERVICE\YumTunnel$<name>), so the kill switch lets only
    # that service through - not a copy of YumTunnel.exe someone starts. Used from the service's next start.
    param([string]$Service)
    $r=Invoke-VpnSc ('sidtype "{0}" unrestricted' -f $Service)
    if($r.Code -ne 0){ throw ('Windows did not give the tunnel service its own identity: {0}' -f $r.Output.Trim()) }
}

function Remove-VpnLeftBlock {
    # 5.29.3 (Q-048, QA): an internet block whose tunnel, engine and marker are gone (YUMRAM was uninstalled with the VPN on).
    # Nothing names it any more, so "--unblock <name>" can't be used. YumTunnelUnblock can: it removes the block of every YUMRAM
    # tunnel that isn't on this PC or is stopped. It is installed from the checked engine, run once and taken away again when
    # it wasn't there before. YUMRAM asks Windows afterwards whether the block is really gone.
    $svc='YumTunnelUnblock'; $had=[bool](Get-Service -Name $svc -ErrorAction SilentlyContinue)
    if(@(Get-Service -Name 'YumTunnel$*' -ErrorAction SilentlyContinue | Where-Object { [string]$_.Status -ne 'Stopped' }).Count){ throw 'A YUMRAM VPN is running. Use Turn VPN off or Disconnect on the VPN page.' }
    Protect-VpnFolder -Path $script:VpnRoot
    try{
        Install-VpnUnblockService -Source $EngineFile -Hash $EngineHash
        $r=Invoke-VpnSc ('start "{0}"' -f $svc)
        if($r.Code -ne 0){ throw ('Windows did not start the VPN unblock service: {0}' -f ([string]$r.Output).Trim()) }
        for($i=0;$i -lt 240;$i++){ if([string](Get-Service -Name $svc).Status -eq 'Stopped'){ break }; Start-Sleep -Milliseconds 250 }
        if([string](Get-Service -Name $svc).Status -ne 'Stopped'){ throw 'Removing the VPN''s internet block took too long.' }
    }finally{
        if(-not $had){
            [void](Invoke-VpnSc ('delete "{0}"' -f $svc))
            $exe=Join-Path $script:VpnRoot 'YumUnblock.exe'
            for($i=0;$i -lt 20 -and [IO.File]::Exists($exe);$i++){ try{ [IO.File]::Delete($exe) }catch{ Start-Sleep -Milliseconds 250 } }
        }
    }
}

function Register-VpnBootCleanup {
    # 5.28.9 (CEO, GitHub #61): a one-shot SYSTEM start-up task for the seconds of an engine swap - after a power loss
    # then, it removes tunnel $N's block at the next Windows start (only a block from an earlier Windows start, with the
    # tunnel off) and deletes itself. Made as administrator, so this account cannot change it.
    # 5.28.9.2 (probe65): a top-level name, as YumTunnel.exe's TaskName() - a task named \YUMRAM (the no-prompt start)
    # means there can be no \YUMRAM\ task folder.
    param([string]$N)
    if(-not (Test-VpnTunnelName $N)){ throw 'The tunnel name has characters Windows does not allow.' }
    $exe=Join-Path $script:VpnRoot 'YumUnblock.exe'
    $r=Invoke-VpnTool -File (Join-Path $script:VpnSys 'schtasks.exe') -Arguments ('/Create /F /TN "\YUMRAM VPN boot cleanup {0}" /SC ONSTART /RU SYSTEM /RL HIGHEST /TR "\"{1}\" --boot-cleanup {0}"' -f $N,$exe) -TimeoutSeconds 60
    if($r.Code -ne 0){ throw ('Windows did not add the start-up safety step: {0}' -f ([string]$r.Output).Trim()) }
}

function Unregister-VpnBootCleanup {
    param([string]$N)
    if(-not (Test-VpnTunnelName $N)){ return }
    # 5.28.9.2: also the 5.28.9.1 name, if a PC without the no-prompt start ever made it (only deleted, never created).
    foreach($tn in ('\YUMRAM VPN boot cleanup {0}' -f $N),('\YUMRAM\VPN boot cleanup {0}' -f $N)){
        [void](Invoke-VpnTool -File (Join-Path $script:VpnSys 'schtasks.exe') -Arguments ('/Delete /F /TN "{0}"' -f $tn) -TimeoutSeconds 60)
    }
}

function Update-VpnEngineKeepingBlock {
    # 5.28.9 (CEO, GitHub #61) "Update VPN and reconnect": an engine from before 5.28.9.1 takes its kill switch along when
    # it stops, so a plain swap would open the internet. In this order: check the new engine; set up YumTunnelUnblock;
    # give the running tunnels' services their own SID; per running tunnel a start-up safety task, then its block as
    # lasting filters the new engine takes over (--block writes the session marker first) and a "protected" mark; stop
    # the old engine; swap; start with Windows on, then start (the new engine sets it back). A failure after the block
    # leaves this PC blocked - Turn VPN off clears that without a prompt. A failure before it changes nothing.
    if($UserSid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$'){ throw 'The request to update the VPN is incomplete.' }
    $exe=Join-Path $script:VpnRoot 'YumTunnel.exe'; $prev=Join-Path $script:VpnRoot 'YumTunnel.previous.exe'
    $new=Join-Path $script:VpnRoot ('YumTunnel-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.exe')
    Copy-VpnEngineChecked -Source $EngineFile -Hash $EngineHash -To $new
    try{
        Install-VpnUnblockService -Source $new -Hash $EngineHash
        $running=@(Get-Service -Name 'YumTunnel$*' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' } | ForEach-Object { $_.Name.Substring(10) } | Where-Object { Test-VpnTunnelName $_ })
        foreach($n in @(@($running)+@($Name) | Sort-Object -Unique)){
            $svc='YumTunnel$'+$n
            if(Get-Service -Name $svc -ErrorAction SilentlyContinue){ Set-VpnServiceSid -Service $svc; Set-VpnServiceAccess -Service $svc -UserSid $UserSid; $pr=Get-VpnServiceProblem -Service $svc -Image '' -UserSid $UserSid; if($pr){ throw $pr } }
        }
        $boot=Get-VpnBootId; $enc=New-Object Text.UTF8Encoding $false
        foreach($n in $running){
            Register-VpnBootCleanup -N $n
            $r=Invoke-VpnTool -File $new -Arguments ('--block {0}' -f $n) -TimeoutSeconds 60
            if($r.Code -ne 0){
                # Not made lasting: undone (the old engine still runs with its own block, so nothing leaks).
                [void](Invoke-VpnTool -File $new -Arguments ('--unblock {0}' -f $n) -TimeoutSeconds 60); Unregister-VpnBootCleanup -N $n
                throw ('The VPN''s block could not be made lasting, so the VPN was not updated: {0}' -f ([string]$r.Output).Trim())
            }
            Write-VpnFile -Path (Join-Path $script:VpnStatus ($n+'.protect')) -Bytes ($enc.GetBytes(('bootid={0}' -f $boot)))
        }
        # From here a failure leaves the block on (the CEO's rule): "No answer", and Turn VPN off clears it.
        foreach($n in $running){ Stop-VpnTunnelForUpdate -N $n }
        if([IO.File]::Exists($exe)){ if([IO.File]::Exists($prev)){ [IO.File]::Delete($prev) }; [IO.File]::Move($exe,$prev) }
        try{ [IO.File]::Move($new,$exe) }catch{ if(-not [IO.File]::Exists($exe) -and [IO.File]::Exists($prev)){ [IO.File]::Move($prev,$exe) }; throw }
        foreach($n in $running){
            $svc='YumTunnel$'+$n
            [void](Invoke-VpnSc ('config "{0}" start= auto' -f $svc))
            Clear-VpnOffNote -N $n
            Start-Service -Name $svc
            Unregister-VpnBootCleanup -N $n
        }
        foreach($old in 'YumTunnel.sha256'){ $o=Join-Path $script:VpnRoot $old; if([IO.File]::Exists($o)){ [IO.File]::Delete($o) } }
    } finally { if([IO.File]::Exists($new)){ try{ [IO.File]::Delete($new) }catch{} } }
}

function Remove-VpnTunnel {
    # Both engines: the WireGuard app's tunnel service (through the app, when it is the signed one), YUMRAM's own
    # service, and the tunnel's config, options and status. Only files named after the checked tunnel name.
    $errs=@()
    if($Exe){ try{ if(Test-VpnWireGuardApp -Path $Exe){ [void](Invoke-VpnTool -File ([IO.Path]::GetFullPath($Exe)) -Arguments ('/uninstalltunnelservice "{0}"' -f $Name) -TimeoutSeconds 60) } }catch{ $errs+=$_.Exception.Message } }
    $svc='YumTunnel$'+$Name
    try{ if(Get-Service -Name $svc -ErrorAction SilentlyContinue){ Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue; [void](Invoke-VpnSc ('delete "{0}"' -f $svc)) } }catch{ $errs+=$_.Exception.Message }
    # 5.28.9 (GitHub #61): a crashed engine's kill switch stays until removed - after the service is gone, so nothing re-adds it.
    # Its session marker goes only once the filters are gone (kept, the next Windows start still removes them).
    $unblocked=$false
    try{ $u=Invoke-VpnUnblock -N $Name; if($u){ $errs+=$u }else{ $unblocked=$true } }catch{ $errs+=$_.Exception.Message }
    if($unblocked){ try{ Unregister-VpnBootCleanup -N $Name }catch{} }
    $gone=@((Join-Path $script:VpnWgStore ($Name+'.conf')),(Join-Path $script:VpnRoot ($Name+'.conf')),(Join-Path $script:VpnRoot ($Name+'.options')),(Join-Path $script:VpnStatus ($Name+'.json')),(Join-Path $script:VpnStatus ($Name+'.server')),(Join-Path $script:VpnStatus ($Name+'.off')),(Join-Path $script:VpnStatus ($Name+'.protect')))
    if($unblocked){ $gone+=(Join-Path $script:VpnStatus ($Name+'.session')) }
    foreach($f in $gone){
        try{ if([IO.File]::Exists($f)){ [IO.File]::Delete($f) } }catch{ $errs+=$_.Exception.Message }
    }
    return $errs
}

function Invoke-VpnAddKeepingOld {
    # 5.28.7: a tunnel that is being replaced (free VPN repair or upgrade) keeps its old config when anything fails.
    # 5.28.8 (CEO, the owner's dead free VPN): the result also says which config is on disk at the end (ConfNew), and
    # a failed put-back is reported, not swallowed. YUMRAM then keeps the Cloudflare device that matches the config
    # on disk (Complete-YumWarpSwap) - never one whose key is not in the config.
    param([string]$Text,[switch]$Own)
    $confPath=$(if($Own){ Join-Path $script:VpnRoot ($Name+'.conf') }else{ Join-Path $script:VpnWgStore ($Name+'.conf') })
    $optPath=Join-Path $script:VpnRoot ($Name+'.options')
    $old=$null; $oldOpt=$null
    try{ if([IO.File]::Exists($confPath) -and -not (Test-VpnReparse $confPath)){ $old=[IO.File]::ReadAllBytes($confPath) } }catch{}
    try{ if($Own -and [IO.File]::Exists($optPath) -and -not (Test-VpnReparse $optPath)){ $oldOpt=[IO.File]::ReadAllBytes($optPath) } }catch{}
    $o=[pscustomobject]@{State='';ConfNew=$false;Errors=@()}
    try{
        $o.State=[string]($(if($Own){ Add-VpnOwnTunnel -Text $Text }else{ Add-VpnWireGuardTunnel -Text $Text }) | Select-Object -Last 1)
        $o.ConfNew=$true
    }catch{
        $o.Errors+=$_.Exception.Message
        if($null -ne $old){
            try{
                Stop-Service -Name $(if($Own){'YumTunnel$'+$Name}else{'WireGuardTunnel$'+$Name}) -Force -ErrorAction SilentlyContinue
                Write-VpnFile -Path $confPath -Bytes $old
                if($null -ne $oldOpt){ Write-VpnFile -Path $optPath -Bytes $oldOpt }
            }catch{ $o.Errors+=('The previous VPN config could not be put back: '+$_.Exception.Message) }
        }
        # Which config is there now? Compared byte for byte in memory, never shown.
        try{
            if([IO.File]::Exists($confPath)){
                $now=[IO.File]::ReadAllBytes($confPath); $new=(New-Object Text.UTF8Encoding $false).GetBytes($Text)
                try{ $o.ConfNew=(($now.Length -eq $new.Length) -and -not @(for($i=0;$i -lt $now.Length;$i++){ if($now[$i] -ne $new[$i]){ 1; break } }).Count) }
                finally{ [Array]::Clear($now,0,$now.Length); [Array]::Clear($new,0,$new.Length) }
            }
        }catch{}
    }finally{ if($null -ne $old){ [Array]::Clear($old,0,$old.Length) }; if($null -ne $oldOpt){ [Array]::Clear($oldOpt,0,$oldOpt.Length) } }
    return $o
}

# ------------------------------------------------------------------ 5.28.9 (CEO, A1): the free VPN's repair while blocked
# The free VPN's key is not known at Cloudflare any more and its kill switch blocks the internet, so YUMRAM cannot reach
# Cloudflare. The engine can (its service-SID filter): this step asks it, through a one-shot request and control code
# 130, to register the new key YUMRAM made, reads Cloudflare's answer, and puts the new key into the same tunnel. In
# this order: register -> write the config -> reconnect in place (the engine keeps every filter) -> check the handshake
# and traffic -> only then is it done (YUMRAM then lets Cloudflare forget the old device). Anything failing before the
# check puts the old config back (reconnected in place again); the block stays on the whole time. The private key
# never goes to the engine's request - only into the tunnel's config, as always.
$script:VpnRepairEngine=[version]'5.28.9.3'
$script:VpnKeyRx='\A[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=\z'

function Read-VpnRepairKeys {
    # The new key YUMRAM made, sealed like a config: "privatekey=", "publickey=", "tos=" and "ver=" lines, nothing else.
    param([string]$Text)
    $f=@{}
    foreach($l in ([string]$Text -split "`r`n")){
        if($l -eq ''){ continue }
        if($l -cnotmatch '\A(privatekey|publickey|tos|ver)=([\x21-\x7E]{1,64})\z' -or $f.ContainsKey($Matches[1])){ throw 'The repair request is not valid, so nothing was changed.' }
        $f[$Matches[1]]=$Matches[2]
    }
    if($f.Count -ne 4 -or $f.privatekey -cnotmatch $script:VpnKeyRx -or $f.publickey -cnotmatch $script:VpnKeyRx -or $f.tos -cnotmatch '\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z' -or $f.ver -cnotmatch '\A\d{1,4}(\.\d{1,4}){1,3}\z'){ throw 'The repair request is not valid, so nothing was changed.' }
    return [pscustomobject]$f
}

function ConvertFrom-VpnRepairAnswer {
    # Cloudflare's answer (JSON, at most 64 KB) -> the new device: Id, Token, PeerKey, V4, V6. Every value strictly
    # checked; anything else = refused. Pure (tests use it).
    param([byte[]]$Body)
    if($null -eq $Body -or $Body.Length -eq 0 -or $Body.Length -gt 65536){ throw 'Cloudflare''s answer was not understood, so nothing was changed.' }
    try{ $r=(New-Object Text.UTF8Encoding($false,$true)).GetString($Body) | ConvertFrom-Json }catch{ throw 'Cloudflare''s answer was not understood, so nothing was changed.' }
    $peer=$null; try{ $peer=@($r.config.peers)[0] }catch{}
    $id=[string]$r.id; $tok=[string]$r.token; $pk=$(if($peer){[string]$peer.public_key}else{''})
    $v4=''; $v6=''; try{ $v4=[string]$r.config.interface.addresses.v4; $v6=[string]$r.config.interface.addresses.v6 }catch{}
    $ip=$null
    if($id -cnotmatch '\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z' -or $tok -cnotmatch '\A[A-Za-z0-9._~+/=-]{16,2048}\z' -or $pk -cnotmatch $script:VpnKeyRx -or
       $v4 -notmatch '\A\d{1,3}(\.\d{1,3}){3}\z' -or -not [Net.IPAddress]::TryParse($v4,[ref]$ip) -or ($v6 -and ($v6 -notmatch '\A[0-9A-Fa-f:]{2,39}\z' -or -not [Net.IPAddress]::TryParse($v6,[ref]$ip)))){
        throw 'Cloudflare''s answer was not understood, so nothing was changed.'
    }
    return [pscustomobject]@{Id=$id;Token=$tok;PeerKey=$pk;V4=$v4;V6=$v6}
}

function New-VpnRepairedConfigText {
    # The tunnel's config with the new key, the peer key and addresses from Cloudflare - everything else (DNS servers,
    # allowed IPs, endpoint, MTU, comments) exactly as it was, so the engine can use it in place under the same filters.
    # An IPv6 address only where the old config had one. Pure (tests use it).
    param([string]$Old,[string]$PrivateKey,$Device)
    $sec=''; $out=New-Object 'System.Collections.Generic.List[string]'; $hadV6=$false; $seen=@{}
    foreach($l in ($Old -split "`r?`n")){
        $t=$l.Trim()
        if($t -match '^\[(\w+)\]$'){ $sec=$Matches[1].ToLowerInvariant(); $out.Add($l); continue }
        if($t -match '^(\w+)\s*=\s*(.*)$'){
            $k=$Matches[1].ToLowerInvariant(); $v=$Matches[2]
            if($sec -eq 'interface' -and $k -eq 'privatekey'){ $out.Add('PrivateKey = '+$PrivateKey); $seen.pk=1; continue }
            if($sec -eq 'interface' -and $k -eq 'address'){
                $hadV6=([bool]$hadV6 -or $v.Contains(':'))
                $a=@($Device.V4+'/32'); if($v.Contains(':')){ if(-not $Device.V6){ throw 'Cloudflare gave no IPv6 address, so nothing was changed.' }; $a+=($Device.V6+'/128') }
                $out.Add('Address = '+($a -join ', ')); $seen.addr=1; continue
            }
            if($sec -eq 'peer' -and $k -eq 'publickey'){ $out.Add('PublicKey = '+$Device.PeerKey); $seen.peer=1; continue }
        }
        $out.Add($l)
    }
    if($seen.Count -ne 3){ throw 'The free VPN''s config could not be read, so nothing was changed.' }
    return ($out -join "`r`n")
}

function Read-VpnRepairResult {
    # The engine's answer for this nonce: a plain file owned by SYSTEM (or Administrators), at most 66 KB, its header
    # exact and its nonce ours. Deleted after reading, whatever it says. Returns @{Outcome;Status;Body}.
    param([string]$Path,[string]$Nonce)
    try{
        $fi=New-Object IO.FileInfo $Path
        if(($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $fi.Length -gt 67584){ throw 'The VPN engine''s answer could not be used, so nothing was changed.' }
        if((Get-VpnOwnerSid -Path $Path -File) -notin @('S-1-5-18','S-1-5-32-544')){ throw 'The VPN engine''s answer could not be used, so nothing was changed.' }
        $b=[IO.File]::ReadAllBytes($Path)
        $end=-1; for($i=0;$i -lt [Math]::Min($b.Length,400)-3;$i++){ if($b[$i] -eq 13 -and $b[$i+1] -eq 10 -and $b[$i+2] -eq 13 -and $b[$i+3] -eq 10){ $end=$i; break } }
        if($end -lt 0){ throw 'The VPN engine''s answer could not be used, so nothing was changed.' }
        $h=[Text.Encoding]::ASCII.GetString($b,0,$end)
        if($h -cnotmatch '\AYUMRAM repair result 1\r\nnonce=([0-9a-f]{32})\r\noutcome=([a-z]{2,10})\r\nstatus=(\d{1,3})\r\ntype=(Windows|Android|)\z' -or $Matches[1] -cne $Nonce){ throw 'The VPN engine''s answer could not be used, so nothing was changed.' }
        $o=[pscustomobject]@{Outcome=$Matches[2];Status=[int]$Matches[3];Body=$null}
        if($o.Outcome -eq 'ok'){ $o.Body=New-Object byte[] ($b.Length-$end-4); [Array]::Copy($b,$end+4,$o.Body,0,$o.Body.Length) }
        [Array]::Clear($b,0,$b.Length)
        return $o
    } finally { try{ if([IO.File]::Exists($Path)){ [IO.File]::Delete($Path) } }catch{} }
}

function Get-VpnRepairFailText {
    # The plain message for an engine outcome (never what Cloudflare sent). Pure (tests use it).
    param([string]$Outcome,[int]$Status)
    switch($Outcome){
        'soon' { return 'The free VPN was repaired less than a minute ago. Wait a minute, then press Repair VPN again.' }
        'adapter' { return 'This PC has no working internet connection besides the VPN, so the free VPN could not be repaired. Check that the internet works, then try again. Your internet stays blocked until then - Turn VPN off gives it back.' }
        'dns' { return 'The free VPN''s registration server could not be found. This network may block outside name lookups (port 53) - try it on another network, or Turn VPN off for internet without the VPN.' }
        { $_ -in 'tls','answer' } { return 'The free VPN''s registration server could not be reached safely, so nothing was changed. Try again later or on another network, or Turn VPN off for internet without the VPN.' }
        { $_ -in 'connect','timeout' } { return 'The free VPN''s registration server did not answer. This network may block it - try again later or on another network, or Turn VPN off for internet without the VPN.' }
        'http' { return ('Cloudflare did not give the free VPN a new key right now (error {0}), so nothing was changed. Try again later, or Turn VPN off for internet without the VPN.' -f $Status) }
        default { return 'The free VPN could not be repaired, so nothing was changed. Try again later, or Turn VPN off for internet without the VPN.' }
    }
}

function Wait-VpnRepairConnected {
    # After the reconnect: the engine runs the new key (its key ID), a handshake since t0, and traffic after it (a DNS
    # question to the tunnel's own DNS server makes some). $true within Seconds.
    param([string]$N,[datetime]$Since,[string]$KeyId,[int]$Seconds=40)
    $sf=Join-Path $script:VpnStatus ($N+'.json'); $firstRx=-1
    for($i=0;$i -lt ($Seconds*2);$i++){
        Start-Sleep -Milliseconds 500
        try{
            $j=[IO.File]::ReadAllText($sf) | ConvertFrom-Json
            if([string]$j.State -ne 'Connected' -or [string]$j.KeyId -ne $KeyId -or -not [string]$j.LastHandshake){ continue }
            if([datetime]::Parse([string]$j.LastHandshake).ToUniversalTime() -lt $Since){ continue }
            if($firstRx -lt 0){ $firstRx=[long]$j.RxBytes; try{ [void](Resolve-DnsName -Name 'cloudflare.com' -Type A -Server '1.1.1.2' -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop) }catch{}; continue }
            if([long]$j.RxBytes -gt $firstRx){ return $true }
            if($i % 4 -eq 0){ try{ [void](Resolve-DnsName -Name 'cloudflare.com' -Type A -Server '1.1.1.2' -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop) }catch{} }
        }catch{}
    }
    return $false
}

function Invoke-VpnFreeRepair {
    if($UserSid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$'){ throw 'The request to repair the free VPN is incomplete.' }
    $svc='YumTunnel$'+$Name; $confPath=Join-Path $script:VpnRoot ($Name+'.conf')
    if(-not (Get-Service -Name $svc -ErrorAction SilentlyContinue) -or -not [IO.File]::Exists($confPath) -or (Test-VpnReparse $confPath)){ throw 'The free VPN is not set up on this PC, so there is nothing to repair.' }
    $keys=Read-VpnRepairKeys -Text (Read-VpnStaging -Path $Staging -Hash $StagingHash -Entropy $Entropy)
    Protect-VpnFolder -Path $script:VpnRoot
    # An engine before 5.28.9.3 does not know control code 130: the shipped one first, keeping the block.
    $eng=$null; try{ $eng=[version](Get-VpnTunnelEngine -N $Name) }catch{}
    if($null -eq $eng -or $eng -lt $script:VpnRepairEngine){ Update-VpnEngineKeepingBlock }
    # The engine stopped while its block stays (filters and the session marker of this Windows start): starting it takes
    # the block over as a protected run (it never gives up by itself) - the internet stays blocked meanwhile.
    if([string](Get-Service -Name $svc).Status -ne 'Running'){
        if(-not [IO.File]::Exists((Join-Path $script:VpnStatus ($Name+'.session')))){ throw 'The free VPN is not blocking the internet, so YUMRAM repairs it the normal way. Press Connect.' }
        Clear-VpnOffNote -N $Name; Start-Service -Name $svc
        for($i=0;$i -lt 40 -and [string](Get-Service -Name $svc).Status -ne 'Running';$i++){ Start-Sleep -Milliseconds 250 }
    }
    Start-Sleep -Seconds 1   # the engine's own start (its log and status) first
    # The one-shot request: a random nonce and the time, the new PUBLIC key and the same fields YUMRAM sends today.
    $nb=New-Object byte[] 16; $rng=[Security.Cryptography.RandomNumberGenerator]::Create(); try{ $rng.GetBytes($nb) } finally { $rng.Dispose() }
    $nonce=([BitConverter]::ToString($nb).Replace('-','')).ToLowerInvariant()
    $now=[long]([datetime]::UtcNow-[datetime]'1970-01-01').TotalSeconds
    $req=("v=1`r`nnonce={0}`r`ntime={1}`r`nkey={2}`r`ntos={3}`r`nver={4}`r`n" -f $nonce,$now,$keys.publickey,$keys.tos,$keys.ver)
    $reqPath=Join-Path $script:VpnRoot ($Name+'.repair'); $resPath=Join-Path $script:VpnRoot ($Name+'.repair-'+$nonce+'.result')
    Write-VpnFile -Path $reqPath -Bytes ([Text.Encoding]::ASCII.GetBytes($req))
    $r=Invoke-VpnSc ('control "{0}" 130' -f $svc)
    if($r.Code -ne 0){ try{ if([IO.File]::Exists($reqPath)){ [IO.File]::Delete($reqPath) } }catch{}; throw 'The free VPN''s engine did not take the repair request, so nothing was changed. Restart the PC, then try again.' }
    for($i=0;$i -lt 120 -and -not [IO.File]::Exists($resPath);$i++){ Start-Sleep -Milliseconds 500 }
    try{ if([IO.File]::Exists($reqPath)){ [IO.File]::Delete($reqPath) } }catch{}   # not taken: never left behind
    if(-not [IO.File]::Exists($resPath)){ throw 'The free VPN''s engine did not answer the repair request, so nothing was changed. Restart the PC, then try again.' }
    Start-Sleep -Milliseconds 300   # written whole (the engine flushes and closes it)
    $res=Read-VpnRepairResult -Path $resPath -Nonce $nonce
    if($res.Outcome -ne 'ok'){ throw (Get-VpnRepairFailText -Outcome $res.Outcome -Status $res.Status) }
    try{ $dev=ConvertFrom-VpnRepairAnswer -Body $res.Body } finally { [Array]::Clear($res.Body,0,$res.Body.Length) }
    $kid=''; $s=[Security.Cryptography.SHA256]::Create(); try{ $kid=[BitConverter]::ToString($s.ComputeHash([Text.Encoding]::ASCII.GetBytes($keys.publickey))).Replace('-','').Substring(0,12) } finally { $s.Dispose() }
    # 5.28.9 (CEO): Cloudflare has a new device from here on. Its ID and token wait sealed for this Windows account; if the
    # repair fails after this point they go back to YUMRAM as Unused (Write-VpnResult), and YUMRAM tells Cloudflare to
    # forget that device (Core\YumVpn.ps1 Register-YumWarpUnusedDevice) - it is never left registered and unused.
    $sealed=Protect-VpnRepairDevice -Device $dev -KeyId $kid; $script:VpnRepairUnused=$sealed
    # The new config: same tunnel, new key. Checked strictly, written, used in place; the old one kept until it works.
    $old=[IO.File]::ReadAllBytes($confPath)
    try{
        $text=New-VpnRepairedConfigText -Old ((New-Object Text.UTF8Encoding $false).GetString($old)) -PrivateKey $keys.privatekey -Device $dev
        $probs=@(Test-YumWgConfigText -Text $text); if($probs.Count){ throw 'The repaired config could not be made, so nothing was changed.' }
        $nb2=(New-Object Text.UTF8Encoding $false).GetBytes($text); $text=$null
        try{ Write-VpnFile -Path $confPath -Bytes $nb2 } finally { [Array]::Clear($nb2,0,$nb2.Length) }
        $t0=[datetime]::UtcNow.AddSeconds(-1)
        [void](Invoke-VpnSc ('control "{0}" 128' -f $svc))
        if(-not (Wait-VpnRepairConnected -N $Name -Since $t0 -KeyId $kid)){
            Write-VpnFile -Path $confPath -Bytes $old; [void](Invoke-VpnSc ('control "{0}" 128' -f $svc))
            throw 'The free VPN got a new key from Cloudflare, but it did not connect with it, so the old settings were put back. Your internet stays blocked - try again later or on another network, or Turn VPN off for internet without the VPN.'
        }
    } finally { [Array]::Clear($old,0,$old.Length) }
    # Connected with the new key: the device goes back to YUMRAM sealed for this Windows account (DPAPI, the same
    # one-time key as the request) - YUMRAM keeps it and lets Cloudflare forget the old device.
    $script:VpnRepairUnused=''
    return $sealed
}

function Protect-VpnRepairDevice {
    # The new device (its ID, token and key ID) sealed for this Windows account with the request's one-time key (DPAPI).
    param($Device,[string]$KeyId)
    Add-Type -AssemblyName System.Security
    $plain=(New-Object Text.UTF8Encoding $false).GetBytes((ConvertTo-Json -Compress -InputObject ([pscustomobject]@{Id=[string]$Device.Id;Token=[string]$Device.Token;KeyId=$KeyId})))
    try{ return [Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Protect($plain,[Convert]::FromBase64String($Entropy),[Security.Cryptography.DataProtectionScope]::CurrentUser)) }
    finally { [Array]::Clear($plain,0,$plain.Length) }
}

function Write-VpnResult {
    param([bool]$Ok,[string[]]$Errors,[string]$State,[bool]$ConfNew=$false,[string]$Device='',[string]$Unused='')
    $f=Join-Path $script:VpnStatus ('result-'+$ResultId+'.json')
    $o=[pscustomobject]@{Ok=$Ok;Errors=@($Errors);State=$State;ConfNew=$ConfNew}; if($Device){ $o | Add-Member -NotePropertyName Device -NotePropertyValue $Device }
    if($Unused -and -not $Ok){ $o | Add-Member -NotePropertyName Unused -NotePropertyValue $Unused }   # 5.28.9: a failed repair's new device, to forget
    $json=ConvertTo-Json -InputObject $o
    Write-VpnFile -Path $f -Bytes ((New-Object Text.UTF8Encoding $false).GetBytes($json))
    foreach($o in [IO.Directory]::GetFiles($script:VpnStatus,'result-*.json')){ try{ if(([datetime]::UtcNow-[IO.File]::GetLastWriteTimeUtc($o)).TotalHours -gt 1){ [IO.File]::Delete($o) } }catch{} }
}

# ------------------------------------------------------------------ run (only when started with an action)
if($Action){
    if($ResultId -cnotmatch '^[0-9a-f]{32}$'){ exit 3 }
    $err=@(); $state=''; $confNew=$false; $device=''; $script:VpnRepairUnused=''
    try{
        Protect-VpnFolder -Path $script:VpnBase -UsersRead
        Protect-VpnFolder -Path $script:VpnStatus -UsersRead
    }catch{ exit 4 }
    try{
        if(-not (Test-VpnTunnelName $Name)){ throw 'The tunnel name has characters Windows does not allow.' }
        switch($Action){
            { $_ -in 'Add','AddWireGuard' } {
                if($UserSid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$'){ throw 'The request to add a tunnel is incomplete.' }
                $text=Read-VpnStaging -Path $Staging -Hash $StagingHash -Entropy $Entropy
                $probs=@(Test-YumWgConfigText -Text $text)
                if($probs.Count){ throw ('This config cannot be used: '+($probs -join ' ')) }
                $add=Invoke-VpnAddKeepingOld -Text $text -Own:($Action -eq 'Add')
                $state=[string]$add.State; $confNew=[bool]$add.ConfNew; $err+=@($add.Errors)
                $text=$null
            }
            'Remove' { $err+=@(Remove-VpnTunnel) }
            # 5.29.3 (Q-048): a block without a tunnel (see Remove-VpnLeftBlock).
            'RemoveLeftBlock' { Remove-VpnLeftBlock; $state='Done' }
            # 5.28.8: a tunnel added with an older YumTunnel.exe gets the one this YUMRAM ships (hash-checked; running
            # tunnels are stopped and started again by Install-VpnEngine). Nothing else changes.
            'UpdateEngine' {
                Install-VpnEngine -Source $EngineFile -Hash $EngineHash; $state='Updated'
                # 5.28.9 (GitHub #61): a tunnel added before 5.28.9 gets the account's CR right too (reconnect in place).
                $svc='YumTunnel$'+$Name
                if($UserSid -match '^S-1-5-21-\d+-\d+-\d+-\d+$' -and (Get-Service -Name $svc -ErrorAction SilentlyContinue)){
                    Set-VpnServiceAccess -Service $svc -UserSid $UserSid
                    $pr=Get-VpnServiceProblem -Service $svc -Image '' -UserSid $UserSid; if($pr){ throw $pr }
                    Set-VpnServiceSid -Service $svc
                    Install-VpnUnblockService -Source (Join-Path $script:VpnRoot 'YumTunnel.exe') -Hash $EngineHash
                }
            }
            # 5.28.9 (CEO, GitHub #61): "Update VPN and reconnect" - the swap keeps the block (see Update-VpnEngineKeepingBlock).
            'UpdateEngineKeep' { Update-VpnEngineKeepingBlock; $state='Updated' }
            # 5.28.9 (CEO, A1): the free VPN's repair while its kill switch blocks (see Invoke-VpnFreeRepair).
            'RepairFreeVpn' { $device=Invoke-VpnFreeRepair; $state='Repaired' }
            default { throw 'Unknown request.' }
        }
    }catch{ $err+=$_.Exception.Message }
    try{ Write-VpnResult -Ok ($err.Count -eq 0) -Errors $err -State ([string]$state) -ConfNew $confNew -Device $(if($err.Count -eq 0 -and $device){[string]$device}else{''}) -Unused $(if($err.Count){[string]$script:VpnRepairUnused}else{''}) }catch{ exit 5 }
    exit 0
}
