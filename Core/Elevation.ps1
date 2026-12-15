#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.12: administrator without a prompt every time.
#
# ElevationMode (Settings > General):
#   Ask      - default: Windows asks (UAC) each time YUMRAM starts without administrator.
#   NoPrompt - one-time setup creates a scheduled task "YUMRAM" that runs YUMRAM with highest privileges, so there
#              is no prompt (the method Windows power-user tools use). Optional: also start it when you sign in.
#   Never    - never ask; YUMRAM runs without the admin-only reclaim steps.
#
# 5.28.4 (GitHub #16): NoPrompt no longer runs the user's own YUMRAM folder as administrator. Any program running as
# the user can change that folder, and through the task it would have run as administrator with no prompt. Instead:
#   - Setup (needs administrator, so one Windows prompt) copies YUMRAM's program files - never settings or data - to
#     an admin-only folder: Program Files\BMJ Software\YUMRAM NoPrompt\<user SID>. Only SYSTEM and Administrators
#     may change it (explicit, non-inherited permissions, read back after they are set).
#   - The task runs only that copy, through its start.cmd: it first clears environment variables a program running
#     as the user could set to make the administrator PowerShell load its code (.NET profiler/loader settings, module
#     path, PATH, Temp, Windows folder names), then starts App\YUMRAM.ps1 of the copy. The copy reads settings and
#     data from the user's folder (install-root.txt) but never code.
#   - The task's action, arguments, folder, account, sign-in type, run level, triggers and permissions are checked
#     in full - and the copy's folder permissions, start file and version - before every no-prompt start. Anything
#     different is not started: YUMRAM asks Windows once instead (UAC) and that administrator start repairs it.
#   - In-app updates refresh the copy from the downloaded, signature-checked package, before the user's folder.
#     A YUMRAM installed or changed another way no longer matches the copy, so the next start asks Windows once.
# Residual (said in Settings and on GitHub #16): the copy still reads the user's settings and data files, and
# Windows does not treat UAC as a security boundary for the same user. A small signed broker (#9) is the long-term design.

$script:YumElevatedTaskName='YUMRAM'
$script:YumProtectedBaseOverride=''   # tests only: another admin-only base folder
$script:YumAdminSids=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
# Write data/add file, append/add folder, delete child, delete, change permissions, take ownership, generic all/write.
$script:YumWriteRights=(0x2 -bor 0x4 -bor 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000)
$script:YumProgramDirs=@('App','Config','Core','UI')
$script:YumProgramFiles=@('Launcher\YUMRAM.ico','Launcher\SafeZip.cs','Tools\Bench-CpuCare.ps1','LICENSE','VERSION')   # VERSION last: a copy that stopped half-way never matches

function Get-YumElevationMode {
    $m='Ask';try{if($script:Yum.Config.Contains('ElevationMode') -and $script:Yum.Config['ElevationMode']){$m=[string]$script:Yum.Config['ElevationMode']}}catch{}
    if($m -notin @('Ask','NoPrompt','Never')){$m='Ask'}
    return $m
}

function Get-YumElevatedTask {
    try{ return Get-ScheduledTask -TaskName $script:YumElevatedTaskName -TaskPath '\' -ErrorAction Stop }catch{ return $null }
}

function Get-YumCurrentUserSid { return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }

function ConvertTo-YumSid {
    param([string]$Name)
    if(-not $Name){ return '' }
    if($Name -match '^S-1-[0-9-]+$'){ return $Name }
    try{ return (New-Object Security.Principal.NTAccount $Name).Translate([Security.Principal.SecurityIdentifier]).Value }catch{ return '' }
}

function Get-YumSidName {
    param([string]$Sid)
    try{ return (New-Object Security.Principal.SecurityIdentifier $Sid).Translate([Security.Principal.NTAccount]).Value }catch{ return $Sid }
}

function Get-YumProtectedBase {
    # Program Files from Windows' known-folder setting (not an environment variable a program could change).
    if($script:YumProtectedBaseOverride){ return $script:YumProtectedBaseOverride }
    return (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BMJ Software\YUMRAM NoPrompt')
}

function Get-YumProtectedRoot {
    param([string]$Sid=(Get-YumCurrentUserSid))
    return (Join-Path (Get-YumProtectedBase) $Sid)
}

function Test-YumRunningProtected {
    # True in the admin-only copy started by the no-prompt task (its program folder is not the user's YUMRAM folder).
    try{ $r=([string]$script:Yum.Root).TrimEnd('\'); $i=(Get-YumInstallRoot).TrimEnd('\'); return ([bool]$r -and [bool]$i -and ($r -ine $i)) }catch{ return $false }
}

function Get-YumSecurityProblem {
    # '' when only SYSTEM, Administrators or TrustedInstaller own the object or may change it; otherwise why not.
    param([string]$Sddl,[string]$What)
    $sd=$null
    try{ $sd=New-Object Security.AccessControl.RawSecurityDescriptor $Sddl }catch{ return ('the permissions of {0} could not be read' -f $What) }
    if($null -eq $sd.Owner -or $script:YumAdminSids -notcontains $sd.Owner.Value){ return ('{0} is owned by {1}, not by administrators' -f $What,$(if($sd.Owner){Get-YumSidName $sd.Owner.Value}else{'nobody'})) }
    if($null -eq $sd.DiscretionaryAcl){ return ('{0} has no permission list, so anyone could change it' -f $What) }
    foreach($ace in $sd.DiscretionaryAcl){
        if($ace.AceQualifier -ne [Security.AccessControl.AceQualifier]::AccessAllowed){ continue }
        $sid=[string]$ace.SecurityIdentifier.Value
        if($script:YumAdminSids -contains $sid -or $sid -eq 'S-1-3-0' -or $sid -eq 'S-1-3-1'){ continue }   # creator owner/group: applies to what administrators create
        if(([int64]$ace.AccessMask -band $script:YumWriteRights) -ne 0){ return ('{0} can be changed by {1}' -f $What,(Get-YumSidName $sid)) }
    }
    return ''
}

function Test-YumAdminOnlyFolder {
    # '' when the folder (and its parents up to BMJ Software, when it is inside it) is not a link and only
    # administrators can change it; otherwise why not.
    param([Parameter(Mandatory=$true)][string]$Path,[string]$StopAt=(Split-Path -Parent (Get-YumProtectedBase)))
    if(-not [IO.Directory]::Exists($Path)){ return ('{0} is missing' -f $Path) }
    $cur=[IO.Path]::GetFullPath($Path).TrimEnd('\')
    $stop=''; try{ $stop=[IO.Path]::GetFullPath($StopAt).TrimEnd('\') }catch{}
    while($true){
        $di=New-Object IO.DirectoryInfo $cur
        if(($di.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return ('{0} is a link to another place' -f $cur) }
        $sddl=[IO.Directory]::GetAccessControl($cur,'Owner,Access').GetSecurityDescriptorSddlForm('Owner,Access')
        $why=Get-YumSecurityProblem -Sddl $sddl -What $cur; if($why){ return $why }
        if(-not $stop -or $cur -ieq $stop -or -not $cur.StartsWith($stop+'\',[StringComparison]::OrdinalIgnoreCase)){ break }
        $cur=(Split-Path -Parent $cur).TrimEnd('\')
    }
    return ''
}

function Get-YumProtectedStartText {
    # The admin-only copy's start file. Everything is written out in full (no %variables%) when it is created.
    param([Parameter(Mandatory=$true)][string]$ProtectedRoot)
    $sys=[Environment]::SystemDirectory; $win=Split-Path -Parent $sys
    $pf=[Environment]::GetFolderPath('ProgramFiles'); $pf86=[Environment]::GetFolderPath('ProgramFilesX86'); $pd=[Environment]::GetFolderPath('CommonApplicationData')
    $tmp=Join-Path $ProtectedRoot 'Runtime\Temp'
    $lines=@(
        '@echo off',
        'rem YUMRAM no-prompt start (GitHub #16), written by YUMRAM into this administrator-only folder.',
        'rem It clears variables a program running as you could set to load its own code into this administrator PowerShell.',
        ('set "COMSPEC={0}\cmd.exe"' -f $sys),
        ('set "SystemRoot={0}"' -f $win), ('set "windir={0}"' -f $win),
        ('set "ProgramFiles={0}"' -f $pf), ('set "ProgramW6432={0}"' -f $pf), ('set "ProgramFiles(x86)={0}"' -f $pf86), ('set "ProgramData={0}"' -f $pd), ('set "ALLUSERSPROFILE={0}"' -f $pd),
        ('set "PATH={0};{1};{0}\Wbem;{0}\WindowsPowerShell\v1.0"' -f $sys,$win),
        'set "PATHEXT=.COM;.EXE;.BAT;.CMD"',
        ('set "PSModulePath={0}\WindowsPowerShell\v1.0\Modules"' -f $sys),
        'set "__COMPAT_LAYER="',
        'for %%P in (COR_ COMPLUS_ DOTNET_ CORECLR_) do for /f "delims==" %%V in (''set %%P 2^>nul'') do set "%%V="',
        ('set "TEMP={0}"' -f $tmp), ('set "TMP={0}"' -f $tmp),
        ('"{0}\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}"' -f $sys,(Join-Path $ProtectedRoot 'App\YUMRAM.ps1'))
    )
    return (($lines -join "`r`n")+"`r`n")
}

function Get-YumTaskExpectation {
    param([Parameter(Mandatory=$true)][string]$ProtectedRoot)
    return [pscustomobject]@{
        Execute=(Join-Path ([Environment]::SystemDirectory) 'cmd.exe')
        Arguments=('/d /c ""{0}""' -f (Join-Path $ProtectedRoot 'start.cmd'))
        WorkingDirectory=$ProtectedRoot
    }
}

function Get-YumVersionText {
    param([string]$Path)
    try{ return ([IO.File]::ReadAllText($Path)).Trim() }catch{ return '' }
}

function Get-YumElevatedTaskProblem {
    # '' when the "YUMRAM" task is exactly the no-prompt task for this account and its admin-only copy.
    param([string]$ProtectedRoot=(Get-YumProtectedRoot))
    $t=$null
    try{ $svc=New-Object -ComObject Schedule.Service; $svc.Connect(); $t=$svc.GetFolder('\').GetTask($script:YumElevatedTaskName) }catch{ return 'the YUMRAM task is not set up' }
    try{
        $sid=Get-YumCurrentUserSid
        $exp=Get-YumTaskExpectation -ProtectedRoot $ProtectedRoot
        if(-not [bool]$t.Enabled){ return 'the YUMRAM task is turned off' }
        $d=$t.Definition
        $acts=@($d.Actions)
        if($acts.Count -ne 1){ return 'the YUMRAM task does more than start YUMRAM' }
        $a=$acts[0]
        if([int]$a.Type -ne 0){ return 'the YUMRAM task does not start a program' }
        if(-not ([string]$a.Path -ieq $exp.Execute)){ return 'the YUMRAM task starts another program (an older YUMRAM set it up, or it was changed)' }
        if(-not ([string]$a.Arguments -ceq $exp.Arguments)){ return 'the YUMRAM task does not start the admin-only copy (an older YUMRAM set it up, or it was changed)' }
        if(-not (([string]$a.WorkingDirectory).TrimEnd('\') -ieq $exp.WorkingDirectory.TrimEnd('\'))){ return 'the YUMRAM task starts in another folder' }
        $p=$d.Principal
        if((ConvertTo-YumSid ([string]$p.UserId)) -ne $sid){ return 'the YUMRAM task runs as another account' }
        if([int]$p.LogonType -ne 3){ return 'the YUMRAM task is not limited to your signed-in session' }
        if([int]$p.RunLevel -ne 1){ return 'the YUMRAM task does not run as administrator' }
        $trs=@($d.Triggers)
        if($trs.Count -gt 1){ return 'the YUMRAM task has more than one trigger' }
        foreach($tr in $trs){
            if([int]$tr.Type -ne 9){ return 'the YUMRAM task starts at another time than sign-in' }
            if((ConvertTo-YumSid ([string]$tr.UserId)) -ne $sid){ return 'the YUMRAM task starts when another account signs in' }
        }
        $why=Get-YumSecurityProblem -Sddl ([string]$t.GetSecurityDescriptor(5)) -What 'the YUMRAM task'
        if($why){ return $why }
    }catch{ return ('the YUMRAM task could not be checked: {0}' -f $_.Exception.Message) }
    return ''
}

$script:YumProgramListName='program-files.sha256'
function Get-YumProgramFileList {
    # 5.30.0 (CEO, 2026-12-14): the SHA-256 and path of every program file under -Root (the set Copy-YumProgramTree
    # copies), one "hash path" line each, sorted. The admin-only copy keeps its own list (program-files.sha256): VERSION
    # alone missed a reinstall of the same version with other files - the published 5.28.9 setup over a 5.28.9 test build
    # updated only the user's folder, and the admin-only copy kept running the test build. Settings and data live outside
    # these folders, so YUMRAM's own work never changes the list.
    param([Parameter(Mandatory=$true)][string]$Root)
    $Root=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    $rels=New-Object System.Collections.Generic.List[string]
    foreach($d in $script:YumProgramDirs){
        $dir=Join-Path $Root $d; if(-not [IO.Directory]::Exists($dir)){ continue }
        foreach($f in [IO.Directory]::GetFiles($dir,'*',[IO.SearchOption]::AllDirectories)){ $rels.Add($f.Substring($Root.Length+1).ToLowerInvariant()) }
    }
    foreach($f in $script:YumProgramFiles){ if([IO.File]::Exists((Join-Path $Root $f))){ $rels.Add($f.ToLowerInvariant()) } }
    $lines=New-Object System.Collections.Generic.List[string]
    $sha=[Security.Cryptography.SHA256]::Create()
    try{
        foreach($rel in @($rels | Sort-Object -Unique)){
            $lines.Add(('{0} {1}' -f [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes((Join-Path $Root $rel)))).Replace('-','').ToLowerInvariant(),$rel))
        }
    }finally{ $sha.Dispose() }
    return (($lines -join "`r`n")+"`r`n")
}

$script:YumProgramListRow=New-Object regex '^([0-9a-f]{64}) ([^\s:*?"<>|/\\][^:*?"<>|/]*)$'   # relative, backslashes only: never a full path
$script:YumProgramListUp=New-Object regex '(^|\\)\.\.(\\|$)'
function Get-YumProgramListProblem {
    # '' when every file of a program-file list (Get-YumProgramFileList) is in -Root with the same content; otherwise the
    # first difference.
    # DESIGN (CEO-approved, 2026-12-14): ONLY the files the list names are compared. Files only -Root has are NOT: the
    # setup and the updater never remove a file a newer version dropped, so a user's folder keeps old ones YUMRAM no
    # longer loads, while the admin-only copy is refreshed from the clean package. Comparing the whole folder would find
    # the copy out of date after every in-app update and cost "Start without asking" users an extra Windows prompt each
    # time. A real rebuild or reinstall still changes listed files, and that is caught.
    # Runs at most twice per no-prompt start (the user's YUMRAM before it starts the task, then the copy itself), so it
    # stays lean: one precompiled pattern, no cmdlets inside the loop (about 30 ms for 119 files on a desktop PC).
    param([string]$ListText,[Parameter(Mandatory=$true)][string]$Root)
    $Root=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    $rows=([string]$ListText).Split([char[]]"`r`n",[StringSplitOptions]::RemoveEmptyEntries)
    if(-not $rows.Count){ return 'there is no list of its program files' }
    $sha=[Security.Cryptography.SHA256]::Create()
    try{
        foreach($row in $rows){
            $m=$script:YumProgramListRow.Match($row)
            if(-not $m.Success){ return 'its list of program files is damaged' }
            $rel=$m.Groups[2].Value
            if($script:YumProgramListUp.IsMatch($rel)){ return 'its list of program files is damaged' }
            $p=[IO.Path]::Combine($Root,$rel)
            if(-not [IO.File]::Exists($p)){ return ('{0} is missing' -f $rel) }
            if([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($p))).Replace('-','') -ine $m.Groups[1].Value){ return ('{0} differs' -f $rel) }
        }
    }finally{ $sha.Dispose() }
    return ''
}
function Get-YumProtectedCopyProblem {
    # '' when the admin-only copy is intact, belongs to this YUMRAM folder and (unless -IgnoreVersion) is its version
    # with the same program files (5.30.0: also when a reinstall kept the version number).
    param([string]$ProtectedRoot=(Get-YumProtectedRoot),[string]$InstallRoot=(Get-YumInstallRoot),[switch]$IgnoreVersion)
    try{
        $why=Test-YumAdminOnlyFolder -Path $ProtectedRoot; if($why){ return ('the admin-only copy is not safe: {0}' -f $why) }
        foreach($f in 'start.cmd','install-root.txt','VERSION','App\YUMRAM.ps1','App\Bootstrap.ps1'){ if(-not [IO.File]::Exists((Join-Path $ProtectedRoot $f))){ return ('the admin-only copy is missing {0}' -f $f) } }
        foreach($f in 'start.cmd','install-root.txt','App\YUMRAM.ps1'){
            $p=Join-Path $ProtectedRoot $f
            if(((New-Object IO.FileInfo $p).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return ('{0} of the admin-only copy is a link' -f $f) }
            $why=Get-YumSecurityProblem -Sddl ([IO.File]::GetAccessControl($p,'Owner,Access').GetSecurityDescriptorSddlForm('Owner,Access')) -What $p; if($why){ return ('the admin-only copy is not safe: {0}' -f $why) }
        }
        if([IO.File]::ReadAllText((Join-Path $ProtectedRoot 'start.cmd')) -cne (Get-YumProtectedStartText -ProtectedRoot $ProtectedRoot)){ return 'the admin-only copy''s start file is not the one YUMRAM wrote' }
        $ir=([IO.File]::ReadAllText((Join-Path $ProtectedRoot 'install-root.txt'))).Trim().TrimEnd('\')
        if($ir -ine ([string]$InstallRoot).TrimEnd('\')){ return ('the admin-only copy belongs to another YUMRAM folder ({0})' -f $ir) }
        if(-not $IgnoreVersion){
            $a=Get-YumVersionText (Join-Path $ProtectedRoot 'VERSION'); $b=Get-YumVersionText (Join-Path $InstallRoot 'VERSION')
            if($a -ne $b){ return ('the admin-only copy is version {0}, your YUMRAM is {1}' -f $a,$b) }
            # The words "version" stay in both reasons: Start-YumInstalledCopyForRepair hands over to the user's YUMRAM on them.
            $lp=Join-Path $ProtectedRoot $script:YumProgramListName
            if(-not [IO.File]::Exists($lp)){ return ('the admin-only copy of version {0} was made by an older YUMRAM (no list of its program files)' -f $a) }
            $diff=Get-YumProgramListProblem -ListText ([IO.File]::ReadAllText($lp)) -Root $InstallRoot
            if($diff){ return ('the admin-only copy has other program files than your YUMRAM (same version {0}, reinstalled or changed: {1})' -f $a,$diff) }
        }
    }catch{ return ('the admin-only copy could not be checked: {0}' -f $_.Exception.Message) }
    return ''
}

function Get-YumNoPromptProblem {
    # '' when a no-prompt start is safe right now; otherwise the first reason it is not.
    $why=Get-YumElevatedTaskProblem; if($why){ return $why }
    return (Get-YumProtectedCopyProblem)
}

function Test-YumElevatedTaskCurrent { return (-not (Get-YumNoPromptProblem)) }

function Set-YumAdminOnlyAcl {
    # Owner Administrators; SYSTEM and Administrators full control, Users read and run; nothing inherited.
    param([Parameter(Mandatory=$true)][string]$Path)
    $acl=New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
    $acl.SetAccessRuleProtection($true,$false)
    $inh=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'; $none=[Security.AccessControl.PropagationFlags]::None
    foreach($s in 'S-1-5-18','S-1-5-32-544'){ $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier $s),'FullControl',$inh,$none,'Allow'))) }
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'),'ReadAndExecute',$inh,$none,'Allow')))
    [IO.Directory]::SetAccessControl($Path,$acl)
}

function Copy-YumProgramTree {
    # Program files only (the same set a release package has); files an older version had and this one does not
    # are removed. Never settings, logs or data.
    param([Parameter(Mandatory=$true)][string]$From,[Parameter(Mandatory=$true)][string]$To)
    $From=[IO.Path]::GetFullPath($From).TrimEnd('\')
    # Every program folder is checked first (walked without following links): a linked folder anywhere = nothing copied.
    foreach($d in $script:YumProgramDirs){
        $src=Join-Path $From $d
        if(-not [IO.Directory]::Exists($src)){ throw ('{0} is missing from {1}' -f $d,$From) }
        $stack=New-Object System.Collections.Generic.Stack[string]; $stack.Push($src)
        while($stack.Count){
            $cur=$stack.Pop()
            if(((New-Object IO.DirectoryInfo $cur).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){ throw ('{0} is a link; nothing was copied' -f $cur) }
            foreach($sub in [IO.Directory]::GetDirectories($cur)){ $stack.Push($sub) }
        }
    }
    foreach($d in $script:YumProgramDirs){
        $src=Join-Path $From $d; $dst=Join-Path $To $d
        $want=@{}
        foreach($f in [IO.Directory]::GetFiles($src,'*',[IO.SearchOption]::AllDirectories)){
            $rel=$f.Substring($src.Length).TrimStart('\'); $want[$rel.ToLowerInvariant()]=$true
            $out=Join-Path $dst $rel; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $out)); [IO.File]::Copy($f,$out,$true)
        }
        if([IO.Directory]::Exists($dst)){ foreach($f in [IO.Directory]::GetFiles($dst,'*',[IO.SearchOption]::AllDirectories)){ $rel=$f.Substring($dst.Length).TrimStart('\'); if(-not $want.ContainsKey($rel.ToLowerInvariant())){ [IO.File]::Delete($f) } } }
    }
    foreach($f in $script:YumProgramFiles){
        $src=Join-Path $From $f
        if([IO.File]::Exists($src)){ $out=Join-Path $To $f; [void][IO.Directory]::CreateDirectory((Split-Path -Parent $out)); [IO.File]::Copy($src,$out,$true) }
        elseif($f -eq 'VERSION'){ throw ('VERSION is missing from {0}' -f $From) }
    }
}

function Install-YumProtectedCopy {
    # Needs administrator. Creates or refreshes the admin-only copy from -Source: this YUMRAM's own program files
    # (when set up or repaired - an administrator start the user agreed to) or a downloaded update package whose
    # signature was checked (it must then sit in the copy's own admin-only Temp). Returns the copy's folder.
    param([string]$Source=[string]$script:Yum.Root,[string]$InstallRoot=(Get-YumInstallRoot))
    if(-not (Test-YumIsElevated)){ throw 'Setting up the admin-only copy needs administrator.' }
    $prot=Get-YumProtectedRoot
    $src=[IO.Path]::GetFullPath($Source).TrimEnd('\')
    $self=($src -ieq [IO.Path]::GetFullPath($prot).TrimEnd('\'))
    if(-not $self -and (Test-YumRunningProtected)){
        $tmp=[IO.Path]::GetFullPath((Join-Path $prot 'Runtime\Temp')).TrimEnd('\')
        if(-not $src.StartsWith($tmp+'\',[StringComparison]::OrdinalIgnoreCase)){ throw 'The admin-only copy is only refreshed from an update it downloaded and checked itself.' }
    }
    $base=Get-YumProtectedBase
    foreach($dir in @((Split-Path -Parent $base),$base,$prot)){ if(-not [IO.Directory]::Exists($dir)){ [void][IO.Directory]::CreateDirectory($dir) } }
    Set-YumAdminOnlyAcl -Path $prot
    $why=Test-YumAdminOnlyFolder -Path $prot; if($why){ throw ('The admin-only folder is not safe: {0}' -f $why) }
    $list=Join-Path $prot $script:YumProgramListName
    if(-not $self){
        $v=Join-Path $prot 'VERSION'; if([IO.File]::Exists($v)){ [IO.File]::Delete($v) }
        if([IO.File]::Exists($list)){ [IO.File]::Delete($list) }   # a copy that stops half-way never matches
        Copy-YumProgramTree -From $src -To $prot
    }
    [void][IO.Directory]::CreateDirectory((Join-Path $prot 'Runtime\Temp'))
    [IO.File]::WriteAllText((Join-Path $prot 'install-root.txt'),([string]$InstallRoot).TrimEnd('\'),(New-Object Text.UTF8Encoding $false))
    [IO.File]::WriteAllText((Join-Path $prot 'start.cmd'),(Get-YumProtectedStartText -ProtectedRoot $prot),[Text.Encoding]::ASCII)
    # 5.30.0: the copy's own program files, as copied - Get-YumProtectedCopyProblem compares it with the user's YUMRAM.
    $kept=Get-YumProgramFileList -Root $prot
    $diff=Get-YumProgramListProblem -ListText $kept -Root $src; if($diff){ throw ('The admin-only copy did not get the same program files ({0}).' -f $diff) }
    [IO.File]::WriteAllText($list,$kept,[Text.Encoding]::ASCII)
    $why=Get-YumProtectedCopyProblem -ProtectedRoot $prot -InstallRoot $InstallRoot -IgnoreVersion
    if($why){ throw $why }
    if((Get-YumVersionText (Join-Path $prot 'VERSION')) -ne (Get-YumVersionText (Join-Path $src 'VERSION'))){ throw 'The admin-only copy did not get the right version.' }
    return $prot
}

function Set-YumElevatedTaskSecurity {
    # The task: owned by Administrators; SYSTEM and Administrators full control; this account may only read and run it.
    $svc=New-Object -ComObject Schedule.Service; $svc.Connect()
    $t=$svc.GetFolder('\').GetTask($script:YumElevatedTaskName)
    $t.SetSecurityDescriptor(('O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;{0})' -f (Get-YumCurrentUserSid)),0x10)   # 0x10: do not add another entry for the account
}

function Install-YumElevatedTask {
    # Needs administrator (creating a highest-privilege task). Returns @{Success;Message}.
    param([switch]$AtLogon)
    if(-not (Test-YumIsElevated)){return [pscustomobject]@{Success=$false;Message='This needs administrator once to set up. Press Restart as administrator - YUMRAM then finishes the setup by itself.'}}
    try{
        $prot=Install-YumProtectedCopy
        $exp=Get-YumTaskExpectation -ProtectedRoot $prot
        $action=New-ScheduledTaskAction -Execute $exp.Execute -Argument $exp.Arguments -WorkingDirectory $exp.WorkingDirectory
        $user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
        $principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $settings=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -StartWhenAvailable
        $triggers=@();if($AtLogon){$tr=New-ScheduledTaskTrigger -AtLogOn -User $user;$tr.Delay='PT20S';$triggers+=$tr}
        $params=@{TaskName=$script:YumElevatedTaskName;TaskPath='\';Action=$action;Principal=$principal;Settings=$settings;Description='Starts YUMRAM as administrator without a UAC prompt, from its admin-only copy in Program Files (set up in YUMRAM Settings). Choose "Ask each time" in YUMRAM to remove it.';Force=$true}
        if($triggers.Count){$params.Trigger=$triggers}
        Register-ScheduledTask @params | Out-Null
        Set-YumElevatedTaskSecurity
        $why=Get-YumElevatedTaskProblem -ProtectedRoot $prot
        if($why){ try{ Unregister-ScheduledTask -TaskName $script:YumElevatedTaskName -TaskPath '\' -Confirm:$false -ErrorAction Stop }catch{}; throw ('the new task did not check out ({0})' -f $why) }
        try{Write-YumLog ('No-prompt start set up: scheduled task "{0}" runs the admin-only copy in {1}{2}.' -f $script:YumElevatedTaskName,$prot,$(if($AtLogon){', also at sign-in'}else{''}))}catch{}
        return [pscustomobject]@{Success=$true;Message=$(if($AtLogon){'Set up: YUMRAM starts as administrator without asking, also when you sign in.'}else{'Set up: YUMRAM starts as administrator without asking.'})}
    }catch{
        # 5.29.0 (QA, 2026-12-14): "Windows refused" only for a real denial; anything else (a copy that did not match,
        # a task that did not check out) is YUMRAM's own failure and says so plainly.
        $pre=$(if(Test-YumAccessDenied -Exception $_.Exception){'Windows refused to set it up'}else{'Could not set it up'})
        return [pscustomobject]@{Success=$false;Message=('{0}: {1}' -f $pre,$_.Exception.Message)}
    }
}

function Test-YumAccessDenied {
    # $true when Windows itself said no: access denied (also from the Task Scheduler, CIM or a Win32 call) or the
    # administrator prompt was cancelled. Looks through inner exceptions.
    param($Exception)
    $e=$Exception
    for($i=0; $null -ne $e -and $i -lt 8; $i++){
        if($e -is [UnauthorizedAccessException] -or $e -is [Security.SecurityException]){ return $true }
        if([int]$e.HResult -eq -2147024891){ return $true }   # 0x80070005 E_ACCESSDENIED
        if($e -is [ComponentModel.Win32Exception] -and @(5,1223) -contains [int]$e.NativeErrorCode){ return $true }   # access denied, prompt cancelled
        if($e.GetType().FullName -eq 'Microsoft.Management.Infrastructure.CimException'){ try{ if([string]$e.NativeErrorCode -eq 'AccessDenied'){ return $true } }catch{} }
        $e=$e.InnerException
    }
    return $false
}

function Remove-YumProtectedCopy {
    # Needs administrator. Deletes the admin-only copy (not while it is the YUMRAM that is running: its helpers are
    # loaded from it - then it goes at the next administrator start).
    try{
        $prot=Get-YumProtectedRoot
        if(-not [IO.Directory]::Exists($prot) -or -not (Test-YumIsElevated) -or (Test-YumRunningProtected)){ return }
        [IO.Directory]::Delete($prot,$true)
        try{Write-YumLog ('No-prompt start: admin-only copy removed ({0}).' -f $prot)}catch{}
    }catch{}
}

function Remove-YumElevatedTask {
    try{ if($null -ne (Get-YumElevatedTask)){ Unregister-ScheduledTask -TaskName $script:YumElevatedTaskName -TaskPath '\' -Confirm:$false -ErrorAction Stop; try{Write-YumLog 'No-prompt start removed (scheduled task deleted).'}catch{} } }catch{ return $false }
    Remove-YumProtectedCopy
    return $true
}

function Invoke-YumElevationUpkeep {
    # At every administrator start: an older no-prompt task (it ran the user's own folder) is replaced by the admin-only
    # copy; a copy that no longer matches this YUMRAM (updated or reinstalled another way) is refreshed; a copy left
    # after NoPrompt was turned off is removed. In the admin-only copy itself nothing is copied from the user's folder.
    if(-not (Test-YumIsElevated)){ return }
    try{
        $mode=Get-YumElevationMode
        if($mode -eq 'NoPrompt'){
            if(Test-YumRunningProtected){ return }
            $why=Get-YumNoPromptProblem
            if(-not $why){ return }
            $sww=$false; try{ $sww=[bool]$script:Yum.Config['StartWithWindows'] }catch{}
            $r=Install-YumElevatedTask -AtLogon:$sww
            # 5.29.0 (QA): the log says what happened - a failed repair is not 'repaired'.
            try{ Write-YumLog ($(if($r.Success){'No-prompt start repaired ({0}): {1}'}else{'No-prompt start could not be repaired ({0}): {1}'}) -f $why,$r.Message) }catch{}
        } elseif($null -eq (Get-YumElevatedTask)){
            Remove-YumProtectedCopy
        }
    }catch{ try{ Write-YumLogException -Context 'No-prompt upkeep' -Exception $_.Exception }catch{} }
}

function Get-YumElevationHint {
    param([string]$Mode)
    $admin=Test-YumIsElevated
    switch($Mode){
        'NoPrompt'{ if(Test-YumElevatedTaskCurrent){'Set up: YUMRAM starts as administrator without asking. It runs an admin-only copy of its program files (Program Files\BMJ Software) that programs running as you cannot change; settings stay in your YUMRAM folder. Choose "Ask each time" to remove it.'}elseif($admin){'Press Apply to set it up (one time): YUMRAM copies its program files to an admin-only folder in Program Files and starts that copy as administrator without asking. Programs running as you cannot change that copy.'}else{'This needs administrator once to set up (or to finish after an update). Press Restart as administrator - YUMRAM then finishes the setup by itself.'} }
        'Never'{ 'YUMRAM never asks. Free RAM now and automatic care still trim programs; the file cache, memory lists, memory combining and "all users" startup apps are skipped.' }
        default{ $(if($admin){'Windows asks each time YUMRAM starts (running as administrator now).'}else{'Windows asks each time YUMRAM starts (not running as administrator now).'}) }
    }
}

function Test-YumElevationRestartOffer {
    # 5.28.9 (TODO 170): Settings shows "Restart as administrator" under the choice when that choice cannot be finished
    # without administrator: setting up (or repairing) Start without asking, or removing it again. Pure (tested).
    param([string]$Mode,[bool]$Elevated,[bool]$TaskCurrent,[bool]$TaskExists)
    if($Elevated){ return $false }
    if($Mode -eq 'NoPrompt'){ return (-not $TaskCurrent) }
    return $TaskExists
}

function Complete-YumPendingElevationChoice {
    # 5.28.9 (TODO 170): Settings' "Restart as administrator" saves the choice it could not finish (ElevationChoicePending,
    # "Mode|StartWithWindows"); the administrator start finishes it here, once. $null when there was nothing to do.
    $p=''; try{ if($script:Yum.Config.Contains('ElevationChoicePending')){ $p=[string]$script:Yum.Config['ElevationChoicePending'] } }catch{}
    if(-not $p -or -not (Test-YumIsElevated)){ return $null }
    Update-YumConfigValue -Name ElevationChoicePending -Value ''
    $parts=$p -split '\|',2
    if($parts[0] -notin 'Ask','NoPrompt','Never'){ return $null }
    $r=Set-YumElevationChoice -Mode $parts[0] -StartWithWindows ($parts.Count -gt 1 -and $parts[1] -eq 'True')
    try{ Write-YumLog ('Administrator choice finished after the restart ({0}): {1}' -f $parts[0],$r.Message) }catch{}
    return $r
}

function Set-YumElevationChoice {
    # Applies Settings > General > Administrator rights + Start with Windows. Returns @{Success;Message}.
    param([ValidateSet('Ask','NoPrompt','Never')][string]$Mode,[bool]$StartWithWindows)
    $runKey='Software\Microsoft\Windows\CurrentVersion\Run'
    $exe=Join-Path (Get-YumInstallRoot) 'YUMRAM.exe'
    # 5.28.4 (#25): apps set to "Start later" rely on YUMRAM starting with Windows - before that is turned off they go
    # back to normal Windows startup, so none is left switched off with nobody to open it.
    $restored=$null
    if(-not $StartWithWindows -and (Get-Command Restore-YumAllDelayedStarts -ErrorAction SilentlyContinue)){
        try{ $restored=Restore-YumAllDelayedStarts -Why 'YUMRAM no longer starts with Windows' }catch{}
        if($restored -and $restored.Failed){ return [pscustomobject]@{Success=$false;Message=('{0} app(s) set to "Start later" could not be put back to normal Windows startup (they start for all users - run YUMRAM as administrator), so YUMRAM still starts with Windows to open them. Use "Start normally" on the Startup page first.' -f $restored.Failed)} }
    }
    $setRun={param([bool]$On) $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($runKey); try{ if($On -and (Test-Path -LiteralPath $exe)){$k.SetValue('YUMRAM',('"{0}"' -f $exe))}else{$k.DeleteValue('YUMRAM',$false)} }finally{$k.Close()} }
    if($Mode -eq 'NoPrompt'){
        $r=Install-YumElevatedTask -AtLogon:$StartWithWindows
        if(-not $r.Success){return $r}
        & $setRun $false   # the task's sign-in trigger replaces the Run entry
    } else {
        if($null -ne (Get-YumElevatedTask) -and -not (Test-YumIsElevated)){return [pscustomobject]@{Success=$false;Message='Turning off "Start without asking" needs administrator. Press Restart as administrator - YUMRAM then finishes it by itself.'}}
        [void](Remove-YumElevatedTask)
        try{ & $setRun $StartWithWindows }catch{}
    }
    Update-YumConfigValue -Name ElevationMode -Value $Mode
    Update-YumConfigValue -Name StartWithWindows -Value $StartWithWindows
    $msg=Get-YumElevationHint -Mode $Mode
    if($restored -and $restored.Restored){ $msg=('{0} {1} now start(s) with Windows normally again (Start later needs YUMRAM to start with Windows).' -f $msg,($restored.Names -join ', ')) }
    return [pscustomobject]@{Success=$true;Message=$msg}
}

function Start-YumViaElevatedTask {
    # Starting the task needs no elevation; it runs the admin-only copy with highest privileges. Started only when
    # the task and the copy are exactly as YUMRAM set them up (checked right before).
    try{
        $why=Get-YumNoPromptProblem
        if($why){ try{ Write-YumLog ('No-prompt start not used: {0}.' -f $why) }catch{}; return $false }
        Start-ScheduledTask -TaskName $script:YumElevatedTaskName -TaskPath '\' -ErrorAction Stop
        return $true
    }catch{ return $false }
}

function Start-YumInstalledCopyForRepair {
    # In the admin-only copy, when it no longer matches the user's YUMRAM (installed or changed another way): starts the
    # user's YUMRAM with normal rights instead; it finds the copy out of date and asks Windows once, and that
    # administrator start refreshes the copy. $true when it was started (this copy then closes).
    try{
        $why=Get-YumProtectedCopyProblem
        if(-not $why -or $why -notmatch 'version'){ return $false }
        $ir=Get-YumInstallRoot; $exe=Join-Path $ir 'YUMRAM.exe'
        if(-not [IO.File]::Exists($exe) -or -not (Get-Command Start-YumAsDesktopUser -ErrorAction SilentlyContinue)){ return $false }
        [void](Start-YumAsDesktopUser -File $exe -Arguments '' -WorkingDirectory $ir)
        try{ Write-YumLog ('No-prompt start: {0}; started your YUMRAM so Windows can approve the refresh once.' -f $why) }catch{}
        return $true
    }catch{ try{ Write-YumLog ('No-prompt start: could not hand over to your YUMRAM ({0}); running the admin-only copy as it is.' -f $_.Exception.Message) }catch{}; return $false }
}

# ------------------------------------------------------------------ 5.28.4 (GitHub #14, part of #16): checked helpers
# Administrator work runs from fixed helper scripts shipped in Core\Admin, never from a script written to TEMP. The
# administrator PowerShell is given a short command (below) that reads the helper ONCE, checks its SHA-256 against
# the hash taken here before Windows asks, and runs exactly the bytes it checked - nothing is read twice, so a file
# swapped while the prompt is open is refused (exit code 87). Parameters travel inside the command as base64 JSON
# (no quoting tricks), all as text. PSModulePath is set to Windows' own modules before any command is loaded.
function Get-YumAdminScriptCommand {
    param([Parameter(Mandatory=$true)][string]$File,[Parameter(Mandatory=$true)][string]$Hash,[hashtable]$Parameters=@{})
    if($Hash -notmatch '^[0-9A-Fa-f]{64}$'){ throw 'Not a SHA-256 hash.' }
    if($File.Contains('"')){ throw 'Not a usable path.' }
    $p=[ordered]@{}; foreach($k in @($Parameters.Keys | Sort-Object)){ if([string]$k -notmatch '^[A-Za-z]+$'){ throw 'Not a usable parameter name.' }; $p[[string]$k]=[string]$Parameters[$k] }
    $b64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject ([pscustomobject]$p) -Compress)))
    return ("`$ErrorActionPreference='Stop';`$env:PSModulePath=[IO.Path]::Combine([Environment]::SystemDirectory,'WindowsPowerShell\v1.0\Modules');" +
        "`$b=[IO.File]::ReadAllBytes('{0}');`$s=[Security.Cryptography.SHA256]::Create();" +
        "if([BitConverter]::ToString(`$s.ComputeHash(`$b)).Replace('-','') -ne '{1}'){{exit 87}};" +
        "`$p=@{{}};foreach(`$q in ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{2}')) | ConvertFrom-Json).PSObject.Properties){{`$p[`$q.Name]=[string]`$q.Value}};" +
        "& ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString(`$b).TrimStart([char]0xFEFF))) @p;exit `$LASTEXITCODE") -f $File.Replace("'","''"),$Hash.ToUpperInvariant(),$b64
}

function Start-YumVerifiedAdminScript {
    # Starts Core\Admin\<Name> as administrator (Windows asks unless YUMRAM already is). Returns the process.
    # -NoElevate: tests only (runs the same command without administrator rights).
    param([Parameter(Mandatory=$true)][string]$Name,[hashtable]$Parameters=@{},[switch]$NoElevate,[string]$Root)
    if($Name -notmatch '^[A-Za-z]+\.ps1$'){ throw 'Not a YUMRAM helper.' }
    if(-not $Root){ $Root=[string]$script:Yum.Root }
    $file=Join-Path $Root ('Core\Admin\'+$Name)
    $bytes=[IO.File]::ReadAllBytes($file)
    $s=[Security.Cryptography.SHA256]::Create(); try{ $hash=[BitConverter]::ToString($s.ComputeHash($bytes)).Replace('-','') } finally { $s.Dispose() }
    $cmd=Get-YumAdminScriptCommand -File $file -Hash $hash -Parameters $Parameters
    $ps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $a=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-Command',('"{0}"' -f $cmd))
    if($NoElevate){ return (Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden -PassThru -ErrorAction Stop) }
    return (Start-Process -FilePath $ps -ArgumentList $a -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop)
}
# 5.28.4 (GitHub #16): Windows Update, WinGet, Defender and DNS changes run Core\Admin\SystemAdmin.ps1 - one fixed,
# hash-checked helper - instead of a script written to TEMP. Its result is in an admin-only folder you can read.
function Get-YumAdminResultsFolder { return (Join-Path (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'YUMRAM') 'Results') }
function Start-YumSystemAdmin {
    # Returns @{Proc;ResultFile}; throws when Windows' permission prompt is refused.
    param([Parameter(Mandatory=$true)][ValidateSet('WindowsUpdate','Winget','Defender','Dns','Hosts')][string]$Action,[hashtable]$Parameters=@{},[switch]$NoElevate)
    $id=[guid]::NewGuid().ToString('N'); $p=@{Action=$Action;ResultId=$id}; foreach($k in $Parameters.Keys){ $p[$k]=[string]$Parameters[$k] }
    $proc=Start-YumVerifiedAdminScript -Name 'SystemAdmin.ps1' -Parameters $p -NoElevate:$NoElevate
    return [pscustomobject]@{Proc=$proc;ResultFile=(Join-Path (Get-YumAdminResultsFolder) ('result-'+$id+'.json'))}
}

