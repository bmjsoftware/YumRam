# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
#------------------------------------------------------------------ 5.28.4 (GitHub #26): advanced startup inventory
# Everything that starts by itself or stays across sign-in and restart, in the spirit of Sysinternals Autoruns -
# READ-ONLY: nothing here writes to the registry, tasks, services, drivers or browsers (Tests\StartupInventoryTest.ps1
# checks a full scan changes nothing). Only a documented allow-list of Windows auto-start places is read:
#   Logon        Run / RunOnce (this account, all users, 32-bit), policy Run, Startup folders, Active Setup
#   Services     own and shared services that start automatically, by trigger, or are turned off
#   Drivers      boot, system and automatic drivers
#   Tasks        every scheduled task: triggers, actions (programs and COM handlers), account, on/off
#   Explorer     context-menu handlers, icon overlays, shell service objects, browser helper objects
#   Windows      Winlogon, AppInit DLLs, AppCert DLLs, debugger redirection (IFEO), silent-exit monitors,
#                BootExecute, LSA packages, print monitors, WMI event subscriptions
#   Browsers     extensions forced by policy (Chrome, Edge, Brave)
# Every category reports how complete it is: Complete, Partial (some places could not be read), AccessDenied,
# Unsupported - an empty list is never presented as proof that nothing is there.
# Unsigned or unfamiliar does not mean malicious: the threat verdict stays in Core\Security.ps1 (Test-YumThreatCommand).

$script:YumInventoryCategories=@('Logon','Services','Drivers','Tasks','Explorer','Windows','Browsers')
$script:YumInventoryLabels=@{Logon='Sign-in';Services='Services';Drivers='Drivers';Tasks='Scheduled tasks';Explorer='Explorer add-ons';Windows='Windows hooks';Browsers='Browser extensions (policy)'}

function Expand-YumAutostartText {
    # Environment variables plus the NT forms Windows itself accepts in service and driver paths.
    param([string]$Text)
    $t=[Environment]::ExpandEnvironmentVariables(([string]$Text).Trim())
    $win=[Environment]::GetFolderPath('Windows')
    if($t -match '^\\\?\?\\'){ $t=$t.Substring(4) }
    if($t -match '(?i)^\\SystemRoot\\'){ $t=$win+$t.Substring(11) }
    elseif($t -match '(?i)^"?\\SystemRoot\\'){ $t='"'+$win+$t.TrimStart('"').Substring(11) }
    if($t -match '(?i)^(System32|SysWOW64)\\'){ $t=Join-Path $win $t }
    return $t
}

function Resolve-YumAutostartFile {
    # The file a command line starts: quotes, environment variables, rundll32/regsvr32 hosts, missing extensions,
    # bare names that Windows finds in its own folders. '' when nothing file-like is in it.
    param([string]$Command)
    $c=Expand-YumAutostartText $Command
    if(-not $c){ return '' }
    $file=''; $rest=''
    if($c.StartsWith('"')){ $e=$c.IndexOf('"',1); if($e -gt 1){ $file=$c.Substring(1,$e-1); $rest=$c.Substring($e+1).Trim() }else{ $file=$c.Trim('"') } }
    else{
        $m=[regex]::Match($c,'(?i)^((rundll32|regsvr32)(\.exe)?|.+?\.(exe|dll|sys|com|bat|cmd|vbs|vbe|js|jse|wsf|ps1|scr|cpl|ocx|hta|msc|lnk))(?=[\s,]|$)')
        if($m.Success){ $file=$m.Groups[1].Value; $rest=$c.Substring($m.Length).Trim() }else{ $parts=$c -split '\s+',2; $file=$parts[0]; if($parts.Count -gt 1){ $rest=$parts[1] } }
    }
    $leaf=[IO.Path]::GetFileName($file).ToLowerInvariant()
    if($leaf -in 'rundll32.exe','rundll32','regsvr32.exe','regsvr32' -and $rest){
        $r=$rest -replace '^(/s|/i|/u|/n|-s)\s+',''
        $inner=Resolve-YumAutostartFile -Command (($r -split ',',2)[0])
        if($inner){ return $inner }
    }
    $file=$file.Trim()
    if(-not $file -or $file -match '^[/-]'){ return '' }   # only switches (Active Setup's "/UserInstall")
    if($file -notmatch '[\\/]'){
        $win=[Environment]::GetFolderPath('Windows')
        foreach($cand in @((Join-Path $win "System32\$file"),(Join-Path $win $file),(Join-Path $win "System32\$file.exe"),(Join-Path $win "$file.exe"),(Join-Path $win "System32\$file.dll"))){ if([IO.File]::Exists($cand)){ return $cand } }
        return $file
    }
    if(-not [IO.Path]::HasExtension($file) -and [IO.File]::Exists($file+'.exe')){ return ($file+'.exe') }
    return $file
}

function New-YumAutostartRow {
    param([string]$Category,[string]$Name,[string]$Command='',[string]$File='',[string]$Source,[string]$Scope,[bool]$Enabled=$true,[string]$Trigger,[string]$Account='',[string]$Extra='',[switch]$NoFile)
    if(-not $File -and -not $NoFile){ $File=Resolve-YumAutostartFile -Command $Command }
    return [pscustomobject]@{Category=$Category;CategoryText=[string]$script:YumInventoryLabels[$Category];Name=$Name;Command=$Command;File=$File;Source=$Source;Scope=$Scope;Enabled=$Enabled;EnabledText=$(if($Enabled){'On'}else{'Off'});Trigger=$Trigger;Account=$Account;Extra=$Extra
        Publisher='';Signature=$(if($File){'Not checked'}else{'No file'});Microsoft=$false;Version=''}
}

function New-YumInventoryResult {
    param([string]$Category,$Rows,[int]$Unreadable=0,[string]$Message='',[string]$Status='')
    if(-not $Status){ $Status=$(if($Unreadable -gt 0){'Partial'}else{'Complete'}) }
    if($Status -eq 'Partial' -and -not $Message){ $Message=('{0} place(s) could not be read{1}.' -f $Unreadable,$(if(-not (Test-YumInventoryElevated)){' - run YUMRAM as administrator to see everything'}else{''})) }
    return [pscustomobject]@{Category=$Category;Status=$Status;Message=$Message;Rows=@($Rows)}
}

function Test-YumInventoryElevated {
    try{ return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }catch{ return $false }
}

function Open-YumInventoryKey {
    # Opens HKCU/HKLM\Path in the 64-bit view (32-bit places are read through WOW6432Node explicitly).
    # Returns @{Key; Denied}. Never asks for write access.
    param([string]$Hive,[string]$Path)
    $h=switch($Hive){ 'HKCU'{[Microsoft.Win32.RegistryHive]::CurrentUser} 'HKU'{[Microsoft.Win32.RegistryHive]::Users} default{[Microsoft.Win32.RegistryHive]::LocalMachine} }
    try{
        $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey($h,[Microsoft.Win32.RegistryView]::Registry64)
        $k=$base.OpenSubKey($Path,$false)
        return [pscustomobject]@{Key=$k;Denied=$false}
    }catch [System.Security.SecurityException]{ return [pscustomobject]@{Key=$null;Denied=$true} }
    catch [System.UnauthorizedAccessException]{ return [pscustomobject]@{Key=$null;Denied=$true} }
    catch{ return [pscustomobject]@{Key=$null;Denied=$false} }
}

function Get-YumInventoryValue {
    param($Key,[string]$Name)
    try{ return $Key.GetValue($Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }catch{ return $null }
}

$script:YumInventoryRunKeys=@(
    @{Hive='HKCU';Path='Software\Microsoft\Windows\CurrentVersion\Run';Scope='This account';Approved='Run';Why='starts when you sign in'},
    @{Hive='HKCU';Path='Software\Microsoft\Windows\CurrentVersion\RunOnce';Scope='This account';Approved='';Why='starts once at your next sign-in'},
    @{Hive='HKLM';Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Run';Scope='All users';Approved='Run';Why='starts when anyone signs in'},
    @{Hive='HKLM';Path='SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce';Scope='All users';Approved='';Why='starts once at the next sign-in'},
    @{Hive='HKLM';Path='SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run';Scope='All users (32-bit)';Approved='Run32';Why='starts when anyone signs in'},
    @{Hive='HKLM';Path='SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce';Scope='All users (32-bit)';Approved='';Why='starts once at the next sign-in'},
    @{Hive='HKCU';Path='Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run';Scope='This account (policy)';Approved='';Why='started by a policy at sign-in'},
    @{Hive='HKLM';Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run';Scope='All users (policy)';Approved='';Why='started by a policy at sign-in'}
)

function Get-YumInventoryApproved {
    # Task Manager's on/off flag (StartupApproved); no value = on.
    param([string]$Hive,[string]$SubKey,[string]$Name)
    if(-not $SubKey){ return $true }
    $o=Open-YumInventoryKey -Hive $Hive -Path $(if($SubKey -match '\\'){$SubKey}else{'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\'+$SubKey})   # a full path: tests
    if($null -eq $o.Key){ return $true }
    try{ $v=$o.Key.GetValue($Name,$null); if($v -is [byte[]] -and $v.Length -ge 1){ return (($v[0] -band 1) -eq 0) }; return $true }finally{ $o.Key.Close() }
}

function Get-YumInventoryOtherAccountKeys {
    # Run / RunOnce of other accounts that are signed in now (their part of the registry is loaded under HKEY_USERS).
    # Accounts that are not signed in are not loaded - YUMRAM never loads another account's registry file.
    $me=[string][Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $list=New-Object System.Collections.Generic.List[object]
    try{
        $u=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users,[Microsoft.Win32.RegistryView]::Registry64)
        foreach($sid in $u.GetSubKeyNames()){
            if($sid -notmatch '^S-1-5-21-[\d-]+$' -or $sid -eq $me){ continue }
            $nm=$sid; try{ $nm=([Security.Principal.SecurityIdentifier]$sid).Translate([Security.Principal.NTAccount]).Value }catch{}
            foreach($leaf in 'Run','RunOnce'){ [void]$list.Add(@{Hive='HKU';Path=('{0}\Software\Microsoft\Windows\CurrentVersion\{1}' -f $sid,$leaf);Scope=('Account: '+$nm);Approved=$(if($leaf -eq 'Run'){'{0}\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' -f $sid}else{''});Why=$(if($leaf -eq 'Run'){'starts when this account signs in'}else{'starts once at this account''s next sign-in'})}) }
        }
        $u.Close()
    }catch{}
    return $list.ToArray()
}

function Get-YumInventoryLogon {
    # -RunKeys / -StartupFolders / -ActiveSetupPath: other places (tests).
    param($RunKeys=$null,$StartupFolders=$null,[string]$ActiveSetupPath='SOFTWARE\Microsoft\Active Setup\Installed Components')
    if($null -eq $RunKeys){ $RunKeys=@($script:YumInventoryRunKeys)+@(Get-YumInventoryOtherAccountKeys) }
    $rows=New-Object System.Collections.Generic.List[object]; $bad=0
    foreach($rk in @($RunKeys)){
        $o=Open-YumInventoryKey -Hive $rk.Hive -Path $rk.Path
        if($o.Denied){ $bad++; continue }; if($null -eq $o.Key){ continue }
        try{
            foreach($n in $o.Key.GetValueNames()){
                if(-not $n){ continue }
                $cmd=[string](Get-YumInventoryValue $o.Key $n)
                $on=Get-YumInventoryApproved -Hive $rk.Hive -SubKey $rk.Approved -Name $n
                [void]$rows.Add((New-YumAutostartRow -Category 'Logon' -Name $n -Command $cmd -Source ('{0}\{1}' -f $rk.Hive,$rk.Path) -Scope $rk.Scope -Enabled $on -Trigger $rk.Why))
            }
        }catch{ $bad++ }finally{ $o.Key.Close() }
    }
    if($null -eq $StartupFolders){ $StartupFolders=@(@{Path=[Environment]::GetFolderPath('Startup');Scope='This account';Hive='HKCU'},@{Path=[Environment]::GetFolderPath('CommonStartup');Scope='All users';Hive='HKLM'}) }
    foreach($sf in @($StartupFolders)){
        if(-not $sf.Path -or -not [IO.Directory]::Exists($sf.Path)){ continue }
        try{
            foreach($f in [IO.Directory]::GetFiles($sf.Path)){
                $leaf=[IO.Path]::GetFileName($f); if($leaf -ieq 'desktop.ini'){ continue }
                $cmd=$f; $file=$f
                if($leaf -like '*.lnk'){ try{ $sh=New-Object -ComObject WScript.Shell; $l=$sh.CreateShortcut($f); $file=[string]$l.TargetPath; $cmd=('"{0}" {1}' -f $l.TargetPath,$l.Arguments).Trim() }catch{} }
                $on=Get-YumInventoryApproved -Hive $sf.Hive -SubKey 'StartupFolder' -Name $leaf
                [void]$rows.Add((New-YumAutostartRow -Category 'Logon' -Name $leaf -Command $cmd -File $file -Source $f -Scope $sf.Scope -Enabled $on -Trigger 'in the Startup folder: starts when you sign in'))
            }
        }catch{ $bad++ }
    }
    # Active Setup: runs once per account at its first sign-in after a program asks for it.
    if($ActiveSetupPath){
        foreach($view in @($ActiveSetupPath,($ActiveSetupPath -replace '^SOFTWARE\\','SOFTWARE\WOW6432Node\'))){
            $o=Open-YumInventoryKey -Hive 'HKLM' -Path $view
            if($o.Denied){ $bad++; continue }; if($null -eq $o.Key){ continue }
            try{
                foreach($id in $o.Key.GetSubKeyNames()){
                    $k=$null; try{ $k=$o.Key.OpenSubKey($id,$false); if($null -eq $k){ continue }
                        $stub=[string](Get-YumInventoryValue $k 'StubPath'); if(-not $stub){ continue }
                        $nm=[string]$k.GetValue('',''); if(-not $nm){ $nm=$id }
                        $on=$true; try{ $iv=$k.GetValue('IsInstalled',1); $on=([int]$iv -ne 0) }catch{}
                        [void]$rows.Add((New-YumAutostartRow -Category 'Logon' -Name $nm -Command $stub -Source ('HKLM\{0}\{1}' -f $view,$id) -Scope 'All users' -Enabled $on -Trigger 'Active Setup: runs once for each account at its next sign-in'))
                    }catch{ $bad++ }finally{ if($k){ $k.Close() } }
                }
            }finally{ $o.Key.Close() }
        }
    }
    return New-YumInventoryResult -Category 'Logon' -Rows $rows.ToArray() -Unreadable $bad
}

function Get-YumInventoryServices {
    # Services and drivers from HKLM\SYSTEM\CurrentControlSet\Services (Windows' own list; no service is touched).
    # -Kind Services|Drivers. -ServicesPath / -Hive / -Running: another key and running list (tests).
    param([ValidateSet('Services','Drivers')][string]$Kind='Services',[string]$Hive='HKLM',[string]$ServicesPath='SYSTEM\CurrentControlSet\Services',$Running=$null)
    $rows=New-Object System.Collections.Generic.List[object]; $bad=0
    if($null -eq $Running){ $Running=@{}; try{ foreach($s in @(Get-Service -ErrorAction SilentlyContinue)){ if([string]$s.Status -eq 'Running'){ $Running[[string]$s.Name]=$true } } }catch{} }
    $o=Open-YumInventoryKey -Hive $Hive -Path $ServicesPath
    if($o.Denied){ return New-YumInventoryResult -Category $Kind -Rows @() -Status 'AccessDenied' -Message 'Windows did not allow reading the list of services.' }
    if($null -eq $o.Key){ return New-YumInventoryResult -Category $Kind -Rows @() -Status 'Unsupported' -Message 'The list of services was not found.' }
    try{
        foreach($name in $o.Key.GetSubKeyNames()){
            $k=$null
            try{
                $k=$o.Key.OpenSubKey($name,$false); if($null -eq $k){ continue }
                $type=$k.GetValue('Type',$null); $start=$k.GetValue('Start',$null)
                if($null -eq $type -or $null -eq $start){ continue }
                $type=[int]$type; $start=[int]$start
                $isDriver=(($type -band 0x0F) -ne 0); $isService=(($type -band 0x30) -ne 0)
                if($Kind -eq 'Drivers' -and -not $isDriver){ continue }
                if($Kind -eq 'Services' -and -not $isService){ continue }
                $trig=$false; try{ $tk=$k.OpenSubKey('TriggerInfo',$false); if($tk){ $trig=($tk.SubKeyCount -gt 0); $tk.Close() } }catch{}
                $delayed=$false; try{ $delayed=([int]$k.GetValue('DelayedAutostart',0) -eq 1) }catch{}
                # Listed: what starts by itself (boot, system, automatic, by trigger) and services that are turned off.
                $why=switch($start){ 0{'loaded while Windows boots'} 1{'loaded while Windows starts'} 2{ if($delayed){'starts automatically, shortly after Windows starts'}else{'starts automatically with Windows'} } 3{ if($trig){'started by Windows when something it waits for happens (trigger start)'}else{''} } 4{'turned off (Disabled)'} default{''} }
                if(-not $why){ continue }
                if($Kind -eq 'Drivers' -and $start -eq 4){ continue }
                $img=[string](Get-YumInventoryValue $k 'ImagePath')
                $file=''
                $extra=''
                if($isService){
                    try{ $pk=$k.OpenSubKey('Parameters',$false); if($pk){ $dll=[string](Get-YumInventoryValue $pk 'ServiceDll'); $pk.Close(); if($dll){ $file=Expand-YumAutostartText $dll; $extra='runs inside a shared Windows service host (svchost)' } } }catch{}
                    if(-not $img -and -not $file){ continue }
                } else {
                    if(-not $img){ $img=('System32\drivers\{0}.sys' -f $name) }
                    $file=Resolve-YumAutostartFile -Command $img
                }
                $disp=[string]$k.GetValue('DisplayName',''); if($disp -match '^@'){ $disp='' }
                $acct=if($isService){ $a=[string]$k.GetValue('ObjectName',''); if($a){ $a }else{ 'LocalSystem' } }else{ 'Windows kernel' }
                $run=[bool]$Running[$name]
                $row=New-YumAutostartRow -Category $Kind -Name $(if($disp){'{0} ({1})' -f $disp,$name}else{$name}) -Command $img -File $file -Source ('HKLM\{0}\{1}' -f $ServicesPath,$name) -Scope 'Machine' -Enabled ($start -ne 4) -Trigger $why -Account $acct -Extra $extra
                if($isService){ $row.Extra=(@($extra,$(if($run){'running now'}else{'not running now'})) | Where-Object { $_ }) -join '; ' }
                [void]$rows.Add($row)
            }catch{ $bad++ }finally{ if($k){ $k.Close() } }
        }
    }finally{ $o.Key.Close() }
    return New-YumInventoryResult -Category $Kind -Rows $rows.ToArray() -Unreadable $bad
}

function ConvertFrom-YumTaskXml {
    # One scheduled task's definition -> @{Triggers=[string[]]; Actions=@(@{Command;Arguments;File;ComClass}); Account; Highest}.
    # Throws on XML that is not a task definition (the caller reports it as unreadable).
    param([string]$Xml)
    [xml]$x=$Xml
    $root=$x.DocumentElement
    if($null -eq $root -or $root.LocalName -ne 'Task'){ throw 'not a scheduled task definition' }
    $ns=New-Object System.Xml.XmlNamespaceManager($x.NameTable); $ns.AddNamespace('t',[string]$root.NamespaceURI)
    $pre=$(if([string]$root.NamespaceURI){'t:'}else{''})
    $trig=New-Object System.Collections.Generic.List[string]
    foreach($t in @($x.SelectNodes(('//{0}Triggers/*' -f $pre),$ns))){
        $en=$t.SelectSingleNode(('{0}Enabled' -f $pre),$ns); if($en -and [string]$en.InnerText -eq 'false'){ continue }
        $w=switch([string]$t.LocalName){
            'LogonTrigger'{ $u=$t.SelectSingleNode(('{0}UserId' -f $pre),$ns); if($u){'at sign-in of '+[string]$u.InnerText}else{'at any sign-in'} }
            'BootTrigger'{'when Windows starts'} 'IdleTrigger'{'when the PC is idle'} 'EventTrigger'{'when a Windows event is logged'}
            'TimeTrigger'{'at a set time'} 'CalendarTrigger'{'on a schedule'} 'RegistrationTrigger'{'when the task is created or changed'}
            'SessionStateChangeTrigger'{ $s=$t.SelectSingleNode(('{0}StateChange' -f $pre),$ns); 'when a session changes ({0})' -f $(if($s){[string]$s.InnerText}else{'lock/unlock/connect'}) }
            'WnfStateChangeTrigger'{'when Windows signals an internal state change'}
            default{ [string]$t.LocalName } }
        $rep=$t.SelectSingleNode(('{0}Repetition/{0}Interval' -f $pre),$ns); if($rep){ $w+=(', repeating every '+[string]$rep.InnerText) }
        [void]$trig.Add($w)
    }
    $acts=New-Object System.Collections.Generic.List[object]
    foreach($a in @($x.SelectNodes(('//{0}Actions/*' -f $pre),$ns))){
        if($a.LocalName -eq 'Exec'){
            $c=$a.SelectSingleNode(('{0}Command' -f $pre),$ns); $g=$a.SelectSingleNode(('{0}Arguments' -f $pre),$ns)
            $cmd=$(if($c){[string]$c.InnerText}else{''}); $args1=$(if($g){[string]$g.InnerText}else{''})
            $q=if($cmd -match '\s' -and -not $cmd.StartsWith('"')){'"{0}"' -f $cmd}else{$cmd}
            [void]$acts.Add([pscustomobject]@{Command=(('{0} {1}' -f $q,$args1).Trim());File=(Resolve-YumAutostartFile -Command ('{0} {1}' -f $q,$args1));ComClass=''})
        } elseif($a.LocalName -eq 'ComHandler'){
            $id=$a.SelectSingleNode(('{0}ClassId' -f $pre),$ns); $cls=$(if($id){[string]$id.InnerText}else{''})
            [void]$acts.Add([pscustomobject]@{Command=('COM handler {0}' -f $cls);File=(Get-YumComServerFile -Clsid $cls);ComClass=$cls})
        } else { [void]$acts.Add([pscustomobject]@{Command=('{0} action' -f $a.LocalName);File='';ComClass=''}) }
    }
    $acct=''; $hi=$false
    $p=$x.SelectSingleNode(('//{0}Principals/{0}Principal' -f $pre),$ns)
    if($p){ foreach($n in 'UserId','GroupId'){ $v=$p.SelectSingleNode(('{0}{1}' -f $pre,$n),$ns); if($v -and [string]$v.InnerText){ $acct=[string]$v.InnerText; break } }; $rl=$p.SelectSingleNode(('{0}RunLevel' -f $pre),$ns); $hi=($rl -and [string]$rl.InnerText -eq 'HighestAvailable') }
    $acct=switch -Regex ($acct){ '^S-1-5-18$|^SYSTEM$'{'SYSTEM'} '^S-1-5-19$'{'LOCAL SERVICE'} '^S-1-5-20$'{'NETWORK SERVICE'} '^S-1-5-32-545$'{'Users'} '^S-1-5-32-544$'{'Administrators'} default{ $_ } }
    return [pscustomobject]@{Triggers=$trig.ToArray();Actions=$acts.ToArray();Account=$acct;Highest=$hi}
}

function Get-YumComServerFile {
    # The DLL or program behind a COM class id (this account's registration first, then the machine's, then 32-bit).
    param([string]$Clsid)
    if($Clsid -notmatch '^\{[0-9A-Fa-f-]{36}\}$'){ return '' }
    foreach($p in @(@('HKCU',"Software\Classes\CLSID\$Clsid"),@('HKLM',"SOFTWARE\Classes\CLSID\$Clsid"),@('HKLM',"SOFTWARE\WOW6432Node\Classes\CLSID\$Clsid"))){
        foreach($srv in 'InprocServer32','LocalServer32'){
            $o=Open-YumInventoryKey -Hive $p[0] -Path ($p[1]+'\'+$srv)
            if($null -ne $o.Key){ try{ $v=[string](Get-YumInventoryValue $o.Key ''); if($v){ return (Resolve-YumAutostartFile -Command $v) } }finally{ $o.Key.Close() } }
        }
    }
    return ''
}

function Get-YumInventoryTasks {
    # Every scheduled task through the Task Scheduler's own reader (hidden ones too). Folders Windows does not let this
    # account read are counted, not guessed. -Tasks: @(@{Path;Enabled;Xml}) instead of the real list (tests).
    param($Tasks=$null)
    $rows=New-Object System.Collections.Generic.List[object]; $bad=0
    if($null -eq $Tasks){
        $list=New-Object System.Collections.Generic.List[object]
        try{ $svc=New-Object -ComObject Schedule.Service; $svc.Connect() }catch{ return New-YumInventoryResult -Category 'Tasks' -Rows @() -Status 'Unsupported' -Message 'The Task Scheduler could not be reached.' }
        $stack=New-Object System.Collections.Generic.Stack[object]
        try{ $stack.Push($svc.GetFolder('\')) }catch{ return New-YumInventoryResult -Category 'Tasks' -Rows @() -Status 'AccessDenied' -Message 'Windows did not allow reading the scheduled tasks.' }
        while($stack.Count -gt 0){
            $f=$stack.Pop()
            try{ foreach($t in @($f.GetTasks(1))){ try{ [void]$list.Add([pscustomobject]@{Path=[string]$t.Path;Enabled=[bool]$t.Enabled;Xml=[string]$t.Xml}) }catch{ $bad++ } } }catch{ $bad++ }
            try{ foreach($s in @($f.GetFolders(0))){ $stack.Push($s) } }catch{ $bad++ }
        }
        $Tasks=$list.ToArray()
    }
    foreach($t in @($Tasks)){
        try{
            $d=ConvertFrom-YumTaskXml -Xml ([string]$t.Xml)
            $why=if(@($d.Triggers).Count){ 'scheduled task: '+(@($d.Triggers) -join '; ') }else{ 'scheduled task: only when started by a program or by hand' }
            $acts=@($d.Actions); if($acts.Count -eq 0){ $acts=@([pscustomobject]@{Command='(no action)';File='';ComClass=''}) }
            $scope=if([string]$d.Account -in 'SYSTEM','LOCAL SERVICE','NETWORK SERVICE','Administrators','Users',''){'Machine'}else{'Account: '+$d.Account}
            foreach($a in $acts){
                $row=New-YumAutostartRow -Category 'Tasks' -Name ([string]$t.Path) -Command ([string]$a.Command) -File ([string]$a.File) -NoFile:(-not [string]$a.File) -Source ('Task Scheduler: '+[string]$t.Path) -Scope $scope -Enabled ([bool]$t.Enabled) -Trigger $why -Account $(if($d.Account){[string]$d.Account+$(if($d.Highest){' (highest rights)'}else{''})}else{''})
                [void]$rows.Add($row)
            }
        }catch{
            $bad++
            [void]$rows.Add((New-YumAutostartRow -Category 'Tasks' -Name ([string]$t.Path) -Command '' -NoFile -Source ('Task Scheduler: '+[string]$t.Path) -Scope 'Unknown' -Enabled ([bool]$t.Enabled) -Trigger ('its definition could not be read: '+$_.Exception.Message)))
        }
    }
    $msg=''; if(-not (Test-YumInventoryElevated)){ $msg='Tasks of other accounts and some Windows tasks are only visible when YUMRAM runs as administrator.' }
    $r=New-YumInventoryResult -Category 'Tasks' -Rows $rows.ToArray() -Unreadable $bad
    if($msg -and $r.Status -eq 'Complete'){ $r.Status='Partial'; $r.Message=$msg }
    return $r
}

function Get-YumInventoryExplorer {
    # Shell extensions that load into File Explorer (and the old Internet Explorer's helper objects).
    param([string[]]$ClassRoots=@('*','AllFilesystemObjects','Directory','Directory\Background','Folder','Drive'))
    $rows=New-Object System.Collections.Generic.List[object]; $bad=0
    $seen=@{}
    $add={ param([string]$Name,[string]$Clsid,[string]$Source,[string]$Scope,[string]$Why)
        $key=($Clsid+'|'+$Why).ToLowerInvariant(); if($seen.ContainsKey($key)){ return }; $seen[$key]=$true
        $file=Get-YumComServerFile -Clsid $Clsid
        $nm=$Name; if($nm -match '^\{.*\}$'){ try{ $o=Open-YumInventoryKey -Hive 'HKLM' -Path "SOFTWARE\Classes\CLSID\$Clsid"; if($o.Key){ $d=[string]$o.Key.GetValue('',''); $o.Key.Close(); if($d){ $nm=$d } } }catch{} }
        [void]$rows.Add((New-YumAutostartRow -Category 'Explorer' -Name $nm -Command $Clsid -File $file -NoFile:(-not $file) -Source $Source -Scope $Scope -Trigger $Why))
    }
    foreach($hv in @(@('HKCU','Software\Classes','This account'),@('HKLM','SOFTWARE\Classes','All users'))){
        foreach($cr in $ClassRoots){
            $p=('{0}\{1}\shellex\ContextMenuHandlers' -f $hv[1],$cr)
            $o=Open-YumInventoryKey -Hive $hv[0] -Path $p; if($o.Denied){ $bad++; continue }; if($null -eq $o.Key){ continue }
            try{ foreach($n in $o.Key.GetSubKeyNames()){ try{ $k=$o.Key.OpenSubKey($n,$false); $id=[string]$k.GetValue('',''); $k.Close(); if($id -notmatch '^\{'){ $id=$n }; & $add $n $id ('{0}\{1}\{2}' -f $hv[0],$p,$n) $hv[2] ('loads into File Explorer''s right-click menu ({0})' -f $cr) }catch{ $bad++ } } }finally{ $o.Key.Close() }
        }
    }
    foreach($hv in @(@('HKCU','Software','This account'),@('HKLM','SOFTWARE','All users'),@('HKLM','SOFTWARE\WOW6432Node','All users (32-bit)'))){
        $p=$hv[1]+'\Microsoft\Windows\CurrentVersion\Explorer\ShellIconOverlayIdentifiers'
        $o=Open-YumInventoryKey -Hive $hv[0] -Path $p; if($o.Denied){ $bad++ }elseif($o.Key){ try{ foreach($n in $o.Key.GetSubKeyNames()){ try{ $k=$o.Key.OpenSubKey($n,$false); $id=[string]$k.GetValue('',''); $k.Close(); if($id){ & $add $n.Trim() $id ('{0}\{1}\{2}' -f $hv[0],$p,$n) $hv[2] 'loads into File Explorer to draw icon overlays' } }catch{ $bad++ } } }finally{ $o.Key.Close() } }
        $p=$hv[1]+'\Microsoft\Windows\CurrentVersion\ShellServiceObjectDelayLoad'
        $o=Open-YumInventoryKey -Hive $hv[0] -Path $p; if($o.Denied){ $bad++ }elseif($o.Key){ try{ foreach($n in $o.Key.GetValueNames()){ $id=[string]$o.Key.GetValue($n,''); if($id){ & $add $n $id ('{0}\{1}' -f $hv[0],$p) $hv[2] 'loaded by File Explorer when it starts' } } }finally{ $o.Key.Close() } }
        $p=$hv[1]+'\Microsoft\Windows\CurrentVersion\Explorer\ShellServiceObjects'
        $o=Open-YumInventoryKey -Hive $hv[0] -Path $p; if($o.Denied){ $bad++ }elseif($o.Key){ try{ foreach($n in $o.Key.GetSubKeyNames()){ & $add $n $n ('{0}\{1}\{2}' -f $hv[0],$p,$n) $hv[2] 'loaded by File Explorer when it starts' } }finally{ $o.Key.Close() } }
        $p=$hv[1]+'\Microsoft\Windows\CurrentVersion\Explorer\Browser Helper Objects'
        $o=Open-YumInventoryKey -Hive $hv[0] -Path $p; if($o.Denied){ $bad++ }elseif($o.Key){ try{ foreach($n in $o.Key.GetSubKeyNames()){ & $add $n $n ('{0}\{1}\{2}' -f $hv[0],$p,$n) $hv[2] 'browser helper object (loads into Internet Explorer and Explorer)' } }finally{ $o.Key.Close() } }
    }
    return New-YumInventoryResult -Category 'Explorer' -Rows $rows.ToArray() -Unreadable $bad
}

function Get-YumInventoryWindows {
    # High-value Windows hooks (Autoruns' Winlogon, AppInit, Image hijacks, Boot execute, LSA, print monitors, WMI).
    param([switch]$NoWmi)
    $rows=New-Object System.Collections.Generic.List[object]; $bad=0; $notes=New-Object System.Collections.Generic.List[string]
    $read={ param([string]$Hive,[string]$Path) $o=Open-YumInventoryKey -Hive $Hive -Path $Path; if($o.Denied){ $script:YumInvBad++ }; return $o.Key }
    $script:YumInvBad=0
    $add={ param([string]$Name,[string]$Cmd,[string]$Src,[string]$Scope,[string]$Why,[bool]$On=$true,[string]$File='') [void]$rows.Add((New-YumAutostartRow -Category 'Windows' -Name $Name -Command $Cmd -File $File -Source $Src -Scope $Scope -Enabled $On -Trigger $Why)) }
    $splitList={ param([string]$Text) @(([string]$Text) -split '[,\s;]+' | Where-Object { $_ }) }
    # Winlogon: what runs as the desktop shell and right after sign-in.
    foreach($hv in @(@('HKLM','SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon','All users'),@('HKCU','Software\Microsoft\Windows NT\CurrentVersion\Winlogon','This account'))){
        $k=& $read $hv[0] $hv[1]; if($null -eq $k){ continue }
        try{
            foreach($v in 'Userinit','Shell','Taskman','AppSetup','VmApplet'){
                $val=[string](Get-YumInventoryValue $k $v); if(-not $val){ continue }
                foreach($part in @($val -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })){ & $add ('Winlogon {0}' -f $v) $part ('{0}\{1} ({2})' -f $hv[0],$hv[1],$v) $hv[2] $(switch($v){'Shell'{'the desktop shell: starts at every sign-in'} 'Userinit'{'runs at every sign-in, before the desktop'} default{'run by Windows sign-in'}}) }
            }
            try{ $nk=$k.OpenSubKey('Notify',$false); if($nk){ foreach($n in $nk.GetSubKeyNames()){ $sk=$nk.OpenSubKey($n,$false); if($sk){ $dll=[string](Get-YumInventoryValue $sk 'DllName'); $sk.Close(); if($dll){ & $add ('Winlogon notify: '+$n) $dll ('{0}\{1}\Notify\{2}' -f $hv[0],$hv[1],$n) $hv[2] 'loaded by Windows sign-in (old notification package)' } } }; $nk.Close() } }catch{}
        }finally{ $k.Close() }
    }
    # AppInit DLLs: loaded into every program that uses user32.dll (only when LoadAppInit_DLLs is 1).
    foreach($p in @('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows','SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion\Windows')){
        $k=& $read 'HKLM' $p; if($null -eq $k){ continue }
        try{ $list=[string](Get-YumInventoryValue $k 'AppInit_DLLs'); $on=$false; try{ $on=([int]$k.GetValue('LoadAppInit_DLLs',0) -eq 1) }catch{}
             foreach($d in (& $splitList $list)){ & $add ('AppInit DLL: '+[IO.Path]::GetFileName($d)) $d ('HKLM\{0} (AppInit_DLLs)' -f $p) $(if($p -match 'WOW6432'){'Machine (32-bit)'}else{'Machine'}) 'loaded into every program that shows windows' $on } }finally{ $k.Close() }
    }
    # AppCert DLLs: loaded into every program that starts other programs.
    $k=& $read 'HKLM' 'SYSTEM\CurrentControlSet\Control\Session Manager\AppCertDlls'
    if($k){ try{ foreach($n in $k.GetValueNames()){ $d=[string](Get-YumInventoryValue $k $n); if($d){ & $add ('AppCert DLL: '+$n) $d 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\AppCertDlls' 'Machine' 'loaded into every program that starts other programs' } } }finally{ $k.Close() } }
    # Debugger redirection (Image File Execution Options) and silent-exit monitors: start another program instead of / after one.
    foreach($p in @('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options','SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion\Image File Execution Options')){
        $k=& $read 'HKLM' $p; if($null -eq $k){ continue }
        try{ foreach($n in $k.GetSubKeyNames()){ try{ $sk=$k.OpenSubKey($n,$false); if($sk){ $dbg=[string](Get-YumInventoryValue $sk 'Debugger'); $sk.Close(); if($dbg){ & $add ('Instead of {0}' -f $n) $dbg ('HKLM\{0}\{1} (Debugger)' -f $p,$n) 'Machine' ('starts this instead of {0} whenever {0} is started' -f $n) } } }catch{ $script:YumInvBad++ } } }finally{ $k.Close() }
    }
    $k=& $read 'HKLM' 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SilentProcessExit'
    if($k){ try{ foreach($n in $k.GetSubKeyNames()){ $sk=$k.OpenSubKey($n,$false); if($sk){ $mp=[string](Get-YumInventoryValue $sk 'MonitorProcess'); $sk.Close(); if($mp){ & $add ('When {0} closes' -f $n) $mp ('HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SilentProcessExit\{0}' -f $n) 'Machine' ('starts whenever {0} closes' -f $n) } } } }finally{ $k.Close() } }
    # Boot execute, LSA packages, print monitors.
    $k=& $read 'HKLM' 'SYSTEM\CurrentControlSet\Control\Session Manager'
    if($k){ try{ foreach($v in 'BootExecute','SetupExecute','Execute','S0InitialCommand'){ $val=$k.GetValue($v,$null); foreach($line in @($val | Where-Object { $_ })){ $l=[string]$line; $file=if($l -match '^autocheck\s+(\S+)'){ Resolve-YumAutostartFile -Command $Matches[1] }else{ '' }; & $add ('Boot: '+$v) $l ('HKLM\SYSTEM\CurrentControlSet\Control\Session Manager ({0})' -f $v) 'Machine' 'runs while Windows starts, before sign-in' $true $file } } }finally{ $k.Close() } }
    $win=[Environment]::GetFolderPath('System')
    $k=& $read 'HKLM' 'SYSTEM\CurrentControlSet\Control\Lsa'
    if($k){ try{ foreach($v in 'Authentication Packages','Notification Packages','Security Packages'){ foreach($pkg in @($k.GetValue($v,$null) | Where-Object { $_ -and $_ -ne '""' })){ $n=[string]$pkg; $f=Join-Path $win ($(if($n -match '\.dll$'){$n}else{"$n.dll"})); & $add ('LSA: '+$n) $n ('HKLM\SYSTEM\CurrentControlSet\Control\Lsa ({0})' -f $v) 'Machine' 'loaded into the Windows sign-in security process (LSA)' $true $f } } }finally{ $k.Close() } }
    $k=& $read 'HKLM' 'SYSTEM\CurrentControlSet\Control\Print\Monitors'
    if($k){ try{ foreach($n in $k.GetSubKeyNames()){ $sk=$k.OpenSubKey($n,$false); if($sk){ $d=[string](Get-YumInventoryValue $sk 'Driver'); $sk.Close(); if($d){ & $add ('Print monitor: '+$n) $d ('HKLM\SYSTEM\CurrentControlSet\Control\Print\Monitors\{0}' -f $n) 'Machine' 'loaded by the print service' $true (Join-Path $win $d) } } } }finally{ $k.Close() } }
    $bad+=$script:YumInvBad
    # WMI event subscriptions: run a command or script when something happens (a favourite hiding place).
    $wmiStatus=''
    if(-not $NoWmi){
        try{
            $cons=@(Get-CimInstance -Namespace 'root\subscription' -ClassName '__EventConsumer' -ErrorAction Stop)
            $binds=@(Get-CimInstance -Namespace 'root\subscription' -ClassName '__FilterToConsumerBinding' -ErrorAction SilentlyContinue)
            foreach($c in $cons){
                $cls=[string]$c.CimClass.CimClassName; $nm=[string]$c.Name
                $cmd=if($cls -eq 'CommandLineEventConsumer'){ [string]$(if($c.CommandLineTemplate){$c.CommandLineTemplate}else{$c.ExecutablePath}) }elseif($cls -eq 'ActiveScriptEventConsumer'){ '{0} script{1}' -f $c.ScriptingEngine,$(if($c.ScriptFileName){': '+$c.ScriptFileName}else{' (inside WMI)'}) }else{ $cls }
                $bound=@($binds | Where-Object { [string]$_.Consumer -match [regex]::Escape($nm) }).Count -gt 0
                [void]$rows.Add((New-YumAutostartRow -Category 'Windows' -Name ('WMI: '+$nm) -Command $cmd -NoFile:($cls -ne 'CommandLineEventConsumer') -Source ('WMI root\subscription '+$cls) -Scope 'Machine' -Enabled $bound -Trigger $(if($bound){'run by WMI when the event it watches happens'}else{'WMI consumer without a trigger (not bound)'})))
            }
        }catch{ $wmiStatus='WMI event subscriptions could not be read'+$(if(-not (Test-YumInventoryElevated)){' - run YUMRAM as administrator to see them'}else{''})+'.'; $bad++ }
    }
    $r=New-YumInventoryResult -Category 'Windows' -Rows $rows.ToArray() -Unreadable $bad
    if($wmiStatus){ $r.Status='Partial'; $r.Message=$wmiStatus }
    return $r
}

function Get-YumInventoryBrowsers {
    # Extensions a policy installs and keeps (users cannot remove them): Chrome, Edge, Brave.
    param($PolicyKeys=@(@('Google\Chrome','Google Chrome'),@('Microsoft\Edge','Microsoft Edge'),@('BraveSoftware\Brave','Brave')),[string]$PolicyRoot='Software\Policies')
    $rows=New-Object System.Collections.Generic.List[object]; $bad=0
    foreach($hv in @(@('HKCU','This account (policy)'),@('HKLM','All users (policy)'))){
        foreach($pk in @($PolicyKeys)){
            $p=('{0}\{1}\ExtensionInstallForcelist' -f $PolicyRoot,$pk[0])
            $o=Open-YumInventoryKey -Hive $hv[0] -Path $p; if($o.Denied){ $bad++; continue }; if($null -eq $o.Key){ continue }
            try{ foreach($n in $o.Key.GetValueNames()){ $v=[string]$o.Key.GetValue($n,''); if(-not $v){ continue }; $id=($v -split ';',2)[0]; $url=$(if($v -match ';(.+)$'){$Matches[1]}else{'its browser''s store'})
                [void]$rows.Add((New-YumAutostartRow -Category 'Browsers' -Name ('{0} extension {1}' -f $pk[1],$id) -Command ('installed from '+$url) -NoFile -Source ('{0}\{1} ({2})' -f $hv[0],$p,$n) -Scope $hv[1] -Trigger ('installed and kept in {0} by a policy - it cannot be removed in the browser' -f $pk[1]))) } }finally{ $o.Key.Close() }
        }
    }
    return New-YumInventoryResult -Category 'Browsers' -Rows $rows.ToArray() -Unreadable $bad
}

function Add-YumInventoryFileInfo {
    # Publisher, signature, file version and "Microsoft" for each row's file. -Cache (hashtable) avoids checking a file
    # twice. Signature: Valid / Unsigned / Invalid (with the reason) / File missing / No file.
    param($Rows,[hashtable]$Cache=@{},[hashtable]$Progress=$null)
    $i=0
    foreach($r in @($Rows)){
        $i++; if($null -ne $Progress){ $Progress.Done=$i }
        $f=[string]$r.File
        if(-not $f){ continue }
        $key=$f.ToLowerInvariant()
        if(-not $Cache.ContainsKey($key)){
            $info=[pscustomobject]@{Signature='File missing';Publisher='';Microsoft=$false;Version=''}
            try{
                $attr=$null; $probe=''
                if($f -match '^[A-Za-z]:\\|^\\\\'){
                    try{ $attr=[IO.File]::GetAttributes($f); if(($attr -band [IO.FileAttributes]::Directory) -ne 0){ $attr=$null; $probe='a folder, not a file' } }
                    catch [System.UnauthorizedAccessException]{ $probe='protected folder (could not check)' }
                    catch [System.IO.IOException]{ $probe='' }
                    catch{ $probe='' }
                }
                if($probe){ $info.Signature=$probe }
                elseif($null -ne $attr){
                    if(($attr -band [IO.FileAttributes]::ReparsePoint) -ne 0){ $info.Signature='Link (not followed)' }
                    else{
                        try{ $info.Version=[string][Diagnostics.FileVersionInfo]::GetVersionInfo($f).FileVersion }catch{}
                        $s=Get-AuthenticodeSignature -LiteralPath $f -ErrorAction Stop
                        $subj=$(if($s.SignerCertificate){[string]$s.SignerCertificate.Subject}else{''})
                        $cn=($subj -replace '^.*?CN="?([^",]+).*$','$1')
                        switch([string]$s.Status){
                            'Valid'{ $info.Signature='Valid'; $info.Publisher=$cn; $info.Microsoft=($subj -match 'O=Microsoft Corporation') }
                            'NotSigned'{ $info.Signature='Unsigned'; try{ $info.Publisher=[string][Diagnostics.FileVersionInfo]::GetVersionInfo($f).CompanyName+' (not verified)' }catch{} }
                            default{ $info.Signature=('Invalid ({0})' -f $s.Status); $info.Publisher=$cn }
                        }
                    }
                } elseif($f -notmatch '[\\/]'){ $info.Signature='Not found' }
            }catch{ $info.Signature='Could not check' }
            $Cache[$key]=$info
        }
        $x=$Cache[$key]; $r.Signature=$x.Signature; $r.Publisher=$x.Publisher; $r.Microsoft=$x.Microsoft; $r.Version=$x.Version
    }
}

function Get-YumAutostartInventory {
    # One category (or all) with file details. -Progress: synchronized hashtable (Category, Done, Total) for the page.
    param([string[]]$Categories=$script:YumInventoryCategories,[hashtable]$Progress=$null,[hashtable]$Cache=@{})
    foreach($c in $Categories){
        if($null -ne $Progress){ $Progress.Category=$c; $Progress.Done=0; $Progress.Total=0; $Progress.Stage='reading' }
        $res=$null
        try{
            $res=switch($c){
                'Logon'{ Get-YumInventoryLogon } 'Services'{ Get-YumInventoryServices -Kind Services } 'Drivers'{ Get-YumInventoryServices -Kind Drivers }
                'Tasks'{ Get-YumInventoryTasks } 'Explorer'{ Get-YumInventoryExplorer } 'Windows'{ Get-YumInventoryWindows } 'Browsers'{ Get-YumInventoryBrowsers }
                default{ New-YumInventoryResult -Category $c -Rows @() -Status 'Unsupported' -Message 'Unknown category.' } }
        }catch{ $res=New-YumInventoryResult -Category $c -Rows @() -Status 'Unsupported' -Message ('Could not be read: '+$_.Exception.Message) }
        if($null -ne $Progress){ $Progress.Total=@($res.Rows).Count; $Progress.Stage='checking signatures' }
        Add-YumInventoryFileInfo -Rows $res.Rows -Cache $Cache -Progress $Progress
        $res
    }
}

function Get-YumAutostartThreatNote {
    # The Security page's own check (Core\Security.ps1), not a second verdict: '' when it sees nothing unusual.
    param($Row)
    try{ if(Get-Command Test-YumThreatCommand -ErrorAction SilentlyContinue){ return [string](Test-YumThreatCommand ([string]$Row.Command)) } }catch{}
    return ''
}
