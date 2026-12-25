#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.21.0: duplicate file finder (Glary Utilities, CCleaner and Wise have one). Only true copies count: same size, then
# the same quick fingerprint (first and last 64 KB), then the same full SHA-256. One copy of every group is always
# kept; the others go to the Recycle Bin only when you tick them and confirm. Skipped on purpose: Windows, Program
# Files and ProgramData (programs ship identical files on purpose), links/junctions, and files under 1 MB.

function Get-YumQuickFingerprint {
    param([string]$Path,[long]$Length)
    $fs=[IO.File]::Open($Path,'Open','Read','ReadWrite')
    try{
        $n=[int][math]::Min(65536,$Length); $buf=New-Object byte[] ($n*2)
        [void]$fs.Read($buf,0,$n)
        if($Length -gt $n){ [void]$fs.Seek(-$n,'End'); [void]$fs.Read($buf,$n,$n) }
        $sha=[Security.Cryptography.SHA256]::Create(); try{ return [BitConverter]::ToString($sha.ComputeHash($buf)) }finally{ $sha.Dispose() }
    }finally{ $fs.Dispose() }
}

if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }

function Get-YumDuplicateSkipNames {
    # 5.28.7 (QA): one list for both searches (duplicates and empty folders), checked by name on every drive. Windows'
    # own folders and old copies of Windows (Windows.old keeps your previous Documents - keeping only that copy would
    # lose the file when Windows clears it), program and app-data folders, and game libraries and launchers (games and
    # programs ship identical files on purpose; removing one breaks them).
    return @('$Recycle.Bin','System Volume Information','$WinREAgent','$SysReset','$GetCurrent','Windows.old','Windows','Recovery','MSOCache','Config.Msi','PerfLogs',
        'ProgramData','AppData','WindowsApps','node_modules','.git',
        'Games','SteamLibrary','steamapps','Steam','XboxGames','Epic Games','GOG Games','GOG Galaxy','Riot Games','EA Games','EA Desktop','Origin Games',
        'Ubisoft','Ubisoft Game Launcher','Battle.net','Blizzard App','Rockstar Games','Amazon Games')
}

function Get-YumOtherAccounts {
    # 5.29.3 (Q-053): the other people on this PC, from Windows' own list of profiles: their folders (Paths), the folder all
    # profiles are in (Root), your own (Mine) and their account numbers (Sids). YUMRAM as administrator can read their files, but
    # they are not yours to tidy. -List/-Root/-MySid/-MyPath: tests.
    param([object[]]$List,[string]$Root,[string]$MySid,[string]$MyPath)
    if(-not $PSBoundParameters.ContainsKey('List')){
        $cached=Get-Variable -Name YumOtherAccounts -Scope Script -ValueOnly -ErrorAction SilentlyContinue; if($null -ne $cached){ return $cached }
        $key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
        try{ $Root=[Environment]::ExpandEnvironmentVariables([string](Get-ItemProperty -LiteralPath $key -ErrorAction Stop).ProfilesDirectory) }catch{}
        if(-not $Root){ $Root=Join-Path $env:SystemDrive 'Users' }
        $List=@(Get-ChildItem -LiteralPath $key -ErrorAction SilentlyContinue | ForEach-Object { try{ [pscustomobject]@{Sid=[string]$_.PSChildName;Path=[Environment]::ExpandEnvironmentVariables([string]$_.GetValue('ProfileImagePath'))} }catch{} })
        $MySid=[string][Security.Principal.WindowsIdentity]::GetCurrent().User.Value; $MyPath=[string]$env:USERPROFILE
    }
    $o=[pscustomobject]@{Root=([string]$Root).TrimEnd('\');Mine=(New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase));Paths=(New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase));Sids=(New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase))}
    if($MyPath){ [void]$o.Mine.Add($MyPath.TrimEnd('\')) }
    foreach($p in @($List | Where-Object { $null -ne $_ -and [string]$_.Sid -match '^S-1-(5-21|12-1)-' })){
        $path=([string]$p.Path).TrimEnd('\')
        if([string]$p.Sid -eq $MySid){ if($path){ [void]$o.Mine.Add($path) } }else{ [void]$o.Sids.Add([string]$p.Sid); if($path){ [void]$o.Paths.Add($path) } }
    }
    if(-not $PSBoundParameters.ContainsKey('MySid')){ $script:YumOtherAccounts=$o }
    return $o
}

function Test-YumOtherAccountFolder {
    # $true for another person's profile folder, and for everything else next to your own in C:\Users (Public, Default, old profiles).
    param([string]$Path,$Accounts=(Get-YumOtherAccounts))
    $p=$Path.TrimEnd('\'); if($Accounts.Mine.Contains($p)){ return $false }
    if($Accounts.Paths.Contains($p)){ return $true }
    if(-not $Accounts.Root -or -not [string]::Equals([string][IO.Path]::GetDirectoryName($p),$Accounts.Root,[StringComparison]::OrdinalIgnoreCase)){ return $false }
    foreach($m in $Accounts.Mine){ if($m.StartsWith($p+'\',[StringComparison]::OrdinalIgnoreCase)){ return $false } }
    return $true
}

function Test-YumOtherAccountFile {
    # $true when Windows says the file belongs to another person on this PC (a shared folder or drive). Unknown = $false.
    param([string]$Path,$Accounts=(Get-YumOtherAccounts))
    if($Accounts.Sids.Count -eq 0){ return $false }
    try{ $s=[IO.File]::GetAccessControl($Path,[Security.AccessControl.AccessControlSections]::Owner).GetOwner([Security.Principal.SecurityIdentifier]); return ($null -ne $s -and $Accounts.Sids.Contains([string]$s.Value)) }catch{ return $false }
}

function Test-YumDuplicateSkipFolder {
    # $true for a folder neither search goes into: a link, a name on the list, "Program Files…" or "$Windows.~…" on any
    # drive, and this PC's own Windows, Program Files and ProgramData folders.
    param([IO.DirectoryInfo]$Dir,[string[]]$Names=@(Get-YumDuplicateSkipNames))
    if($Dir.Attributes -band [IO.FileAttributes]::ReparsePoint){ return $true }
    $n=$Dir.Name
    if($Names -contains $n -or $n -like 'Program Files*' -or $n -like '$Windows.~*'){ return $true }
    if(Test-YumOtherAccountFolder -Path $Dir.FullName){ return $true }   # 5.29.3 (Q-053)
    $full=$Dir.FullName.TrimEnd('\')
    foreach($p in @($env:windir,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramData)){ if($p -and [string]::Equals($full,$p.TrimEnd('\'),[StringComparison]::OrdinalIgnoreCase)){ return $true } }
    return $false
}

function Test-YumUnpackedProgram {
    # 5.28.7 (QA): a program or game unpacked into Downloads or the desktop - a program (.exe) next to its parts (two or
    # more .dll). Its copies are part of it, so that folder and everything in it are left out.
    param($Files)
    $exe=0; $dll=0
    foreach($f in @($Files)){ switch([IO.Path]::GetExtension([string]$f.Name).ToLowerInvariant()){ '.exe'{ $exe++ } '.dll'{ $dll++ } } ; if($exe -ge 1 -and $dll -ge 2){ return $true } }
    return $false
}

function Test-YumProgramFile {
    # Program and game parts are never ticked for you, even outside a program folder.
    param([string]$Name)
    return ([IO.Path]::GetExtension($Name).ToLowerInvariant() -in '.exe','.dll','.sys','.ocx','.drv','.cpl','.msi','.msp','.mui','.pak','.pck','.vpk','.bsa','.ba2','.asset','.assets','.resource','.resources','.bundle','.frag','.vert','.spv','.cso','.shader','.so','.dylib','.jar')
}

function Get-YumFileId {
    # Volume serial + file index: hard links to one file share it (removing one frees nothing). $null when unknown.
    param([string]$Path)
    try{
        Add-YumCompiledType -TypeName 'YumFileId' -Source @'
using System; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class YumFileId {
    [StructLayout(LayoutKind.Sequential)] struct Info { public uint Attr, Created1, Created2, Accessed1, Accessed2, Written1, Written2, Serial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info info);
    public static int Links(string path) {
        using (SafeFileHandle h = CreateFileW(path, 0x80, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (h.IsInvalid) return 0;
            Info i; if (!GetFileInformationByHandle(h, out i)) return 0;
            return (int)i.Links;
        }
    }
    public static string Get(string path) {
        using (SafeFileHandle h = CreateFileW(path, 0x80, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (h.IsInvalid) return null;
            Info i; if (!GetFileInformationByHandle(h, out i)) return null;
            return i.Serial.ToString("X8") + ":" + i.IndexHigh.ToString("X8") + i.IndexLow.ToString("X8");
        }
    }
}
'@
        return [YumFileId]::Get($Path)
    }catch{ return $null }
}

function Get-YumFileLinkCount {
    # How many names the file has (1 = an ordinary file). 0 when unknown.
    param([string]$Path)
    try{ [void](Get-YumFileId -Path $Path); return [YumFileId]::Links($Path) }catch{ return 0 }
}

function Get-YumDistinctRoots {
    # Existing folders only, each once; a folder inside another one in the list is dropped (the outer one covers it).
    param([string[]]$Path)
    $full=@(foreach($p in @($Path)){ if([string]::IsNullOrWhiteSpace($p)){ continue }; try{ $f=[IO.Path]::GetFullPath($p); if([IO.Directory]::Exists($f)){ $f } }catch{} })
    $keep=New-Object System.Collections.Generic.List[string]
    foreach($f in @($full | Sort-Object { $_.TrimEnd('\').Length })){
        $k=$f.TrimEnd('\')+'\'
        $inside=$false; foreach($o in $keep){ if($k.StartsWith($o.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ $inside=$true; break } }
        if(-not $inside){ $keep.Add($f) }
    }
    return $keep.ToArray()
}

function Get-YumUserFolders {
    # The folders where people keep their own files: Desktop, Documents, Downloads, Pictures, Videos, Music (wherever
    # Windows has them - OneDrive too). Only folders that exist, each once.
    $dl=''
    try{ $v=(Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'; if($v){ $dl=[Environment]::ExpandEnvironmentVariables([string]$v) } }catch{}
    if(-not $dl -and $env:USERPROFILE){ $dl=Join-Path $env:USERPROFILE 'Downloads' }
    $list=@([Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('MyDocuments'),$dl,[Environment]::GetFolderPath('MyPictures'),[Environment]::GetFolderPath('MyVideos'),[Environment]::GetFolderPath('MyMusic'))
    return @(Get-YumDistinctRoots -Path $list)
}

function Get-YumDupNoneText {
    # 5.29.3 (line 61): what the window says when the search found no copies. It names what the search leaves out, so
    # "none found" is never read as "there are none". Tested.
    param([bool]$Stopped)
    if($Stopped){ return 'No copies found before you stopped.' }
    return 'No copies found. Not included: files under 1 MB, OneDrive files, program and game folders, other people''s files and files YUMRAM couldn''t read.'
}
function Get-YumDupMovedText {
    # 5.29.3 (line 66): what the window says after moving copies. A file in the Recycle Bin still takes up its space, so no
    # amount is called "freed". Tested.
    param([int]$Removed,[int]$Failed)
    return ('Moved {0} to the Recycle Bin. They still take up space until you empty it.{1}' -f $Removed,$(if($Failed -gt 0){' Not moved: {0} (see below).' -f $Failed}else{''}))
}

function Find-YumDuplicateFiles {
    # Returns groups @{Size;Hash;Wasted;Files=@(@{Path;Name;Folder;Modified})} biggest waste first. $Shared (synchronized)
    # gets Phase / Files / Groups / Cancel for live progress.
    # 5.28.7: -Path takes several folders (the window's "Your folders"). Folders inside another one are walked once, and
    # every file and folder is visited once - the same file must never be offered as a copy of itself (removing the
    # "copy" would remove the only one).
    param([Parameter(Mandatory=$true)][string[]]$Path,[long]$MinBytes=1MB,$Shared)
    $names=@(Get-YumDuplicateSkipNames)
    $bySize=@{}; $count=0
    $seenDirs=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $seenFiles=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $stack=New-Object System.Collections.Generic.Stack[string]
    $roots=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($p in @(Get-YumDistinctRoots -Path $Path)){ $stack.Push($p); [void]$roots.Add($p.TrimEnd('\')) }
    foreach($p in @(Get-YumUserFolders)){ [void]$roots.Add($p.TrimEnd('\')) }   # your own folders, also on a whole-drive search
    if($Shared){ $Shared.Phase='Listing files' }
    while($stack.Count){
        if($Shared -and $Shared['Cancel']){ break }
        $d=$stack.Pop()
        $di=$null; try{ $di=[IO.DirectoryInfo]::new($d) }catch{ continue }
        if(-not $seenDirs.Add($di.FullName.TrimEnd('\'))){ continue }
        try{
            $here=@($di.EnumerateFiles())
            # A program or game unpacked here is left out whole - but never a folder you chose to search or one of
            # your own folders (#48: Downloads
            # with setup.exe and two runtime .dll files at the top was skipped, sub-folders and all).
            if(-not $roots.Contains($di.FullName.TrimEnd('\')) -and (Test-YumUnpackedProgram -Files $here)){ continue }
            foreach($sub in $di.EnumerateDirectories()){
                # 5.28.7: a whole drive can be searched, so the skip list applies on every drive.
                if(Test-YumDuplicateSkipFolder -Dir $sub -Names $names){ continue }
                $stack.Push($sub.FullName)
            }
            foreach($f in $here){
                if($f.Length -lt $MinBytes -or ($f.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System))){ continue }
                if(-not $seenFiles.Add($f.FullName)){ continue }
                $count++; $k=[long]$f.Length
                if(-not $bySize.ContainsKey($k)){ $bySize[$k]=New-Object System.Collections.Generic.List[object] }
                $bySize[$k].Add($f)
            }
        }catch{}
        if($Shared){ $Shared.Files=$count }
    }
    $cands=@($bySize.GetEnumerator() | Where-Object { $_.Value.Count -ge 2 })
    if($Shared){ $Shared.Phase='Comparing files'; $Shared.Total=$cands.Count; $Shared.Done=0 }
    $groups=New-Object System.Collections.Generic.List[object]
    foreach($c in $cands){
        if($Shared -and $Shared['Cancel']){ break }
        $byQuick=@{}
        foreach($f in $c.Value){ try{ $q=Get-YumQuickFingerprint -Path $f.FullName -Length $f.Length; if(-not $byQuick.ContainsKey($q)){ $byQuick[$q]=New-Object System.Collections.Generic.List[object] }; $byQuick[$q].Add($f) }catch{} }
        foreach($q in @($byQuick.Values | Where-Object { $_.Count -ge 2 })){
            $byFull=@{}
            foreach($f in $q){ try{ $h=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash; if(-not $byFull.ContainsKey($h)){ $byFull[$h]=New-Object System.Collections.Generic.List[object] }; $byFull[$h].Add($f) }catch{} }
            foreach($e in @($byFull.GetEnumerator() | Where-Object { $_.Value.Count -ge 2 })){
                # 5.29.3 (Q-053): copies that belong to another person on this PC come last and are never ticked; the one that stays is yours.
                $other=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                foreach($x in $e.Value){ if(Test-YumOtherAccountFile -Path $x.FullName){ [void]$other.Add($x.FullName) } }
                # Refresh metadata before sorting: the filesystem is authoritative for creation timestamps.
                # A full-path tie-breaker makes the retained copy deterministic when timestamps have coarse resolution.
                $ordered=@($e.Value | ForEach-Object { $_.Refresh(); $_ } | Sort-Object @{Expression={ [int]$other.Contains($_.FullName) };Ascending=$true},@{Expression={ [long]$_.CreationTimeUtc.Ticks };Ascending=$true},@{Expression={ [string]$_.FullName };Ascending=$true})
                # 5.28.7 (QA): hard links are one file under two names - removing one frees nothing, so only the first is listed.
                $ids=New-Object 'System.Collections.Generic.HashSet[string]'
                $ordered=@($ordered | Where-Object { $id=Get-YumFileId -Path $_.FullName; ($null -eq $id) -or $ids.Add($id) })
                if($ordered.Count -lt 2){ continue }
                # #48: a file with another name elsewhere (a hard link) frees nothing when moved - Links tells the screen.
                $files=@($ordered | ForEach-Object { [pscustomobject]@{Path=$_.FullName;Name=$_.Name;Folder=$_.DirectoryName;Modified=$_.LastWriteTime.ToString('yyyy-MM-dd');Size=[long]$_.Length;Links=[int](Get-YumFileLinkCount -Path $_.FullName);Other=[bool]$other.Contains($_.FullName)} })
                $free=@($files | Select-Object -Skip 1 | Where-Object { [int]$_.Links -le 1 -and -not $_.Other }).Count
                if($free -lt 1){ continue }   # nothing here would free space
                $groups.Add([pscustomobject]@{Size=[long]$c.Key;Hash=[string]$e.Key;Wasted=[long]$c.Key*$free;Files=$files})
            }
        }
        if($Shared){ $Shared.Done=[int]$Shared.Done+1; $Shared.Groups=$groups.Count }
    }
    return @($groups | Sort-Object Wasted -Descending)
}

function ConvertTo-YumDuplicateRows {
    # Flat list for the screen: each copy with its group (all but the oldest ticked). GroupName is the group's heading,
    # e.g. "3 copies of photo.jpg - 2.0 MB each - 4.0 MB in extra copies".
    param([object[]]$Groups)
    $rows=New-Object System.Collections.Generic.List[object]; $g=0
    foreach($grp in $Groups){
        $g++
        $i=0; $n=@($grp.Files).Count
        $head=('{0} copies of {1}  -  {2} each  -  {3} in extra copies' -f $n,[string]@($grp.Files)[0].Name,(Format-YumBytes ([double]$grp.Size)),(Format-YumBytes ([double]$grp.Wasted)))
        foreach($f in $grp.Files){
            # 5.28.7 (QA): program and game parts (.exe, .dll, .pak…) are never ticked for you.
            $prog=Test-YumProgramFile -Name ([string]$f.Name)
            $linked=($f.PSObject.Properties['Links'] -and [int]$f.Links -gt 1)   # #48: another name of this file stays - moving it frees nothing
            $theirs=($f.PSObject.Properties['Other'] -and [bool]$f.Other)   # 5.29.3 (Q-053)
            $note=$(if($i -eq 0){'Oldest - stays'}elseif($theirs){'Belongs to someone else on this PC'}elseif($linked){'Has another name - frees nothing'}elseif($prog){'Program file - tick only if sure'}else{'Newer copy'})
            $rows.Add([pscustomobject]@{Group=$g;GroupName=$head;Key=$f.Path;Path=$f.Path;Name=$f.Name;Folder=$f.Folder;Modified=$f.Modified;Size=$f.Size;SizeText=(Format-YumBytes ([double]$f.Size));Keep=($i -eq 0);Selected=($i -gt 0 -and -not $prog -and -not $linked -and -not $theirs);Pickable=$true;Program=[bool]$prog;Note=$note})
            $i++
        }
    }
    return $rows.ToArray()
}

function Remove-YumDuplicateCopies {
    # Ticked copies -> Recycle Bin. Refuses to remove every copy of a group. Returns @{Removed;Freed;Failed}.
    param([object[]]$Rows,[switch]$NoRecycleBin)   # -NoRecycleBin: tests only (temp files)
    $removed=0; $freed=[long]0; $failed=@()
    Start-YumRecycleBatch   # 5.29.3 (Q-051): together they must fit in the Recycle Bin, or the first ones would be gone for good
    foreach($grp in @($Rows | Group-Object Group)){
        $left=@($grp.Group | Where-Object { -not [bool]$_.Selected -and [IO.File]::Exists($_.Path) }).Count
        $stay=@($grp.Group | Where-Object { -not [bool]$_.Selected -and [IO.File]::Exists($_.Path) } | Select-Object -First 1)
        $stayPrint=''; if($stay.Count){ try{ $stayPrint=Get-YumQuickFingerprint -Path $stay[0].Path -Length ([IO.FileInfo]::new($stay[0].Path).Length) }catch{} }
        foreach($r in @($grp.Group | Where-Object { [bool]$_.Selected })){
            if(-not [IO.File]::Exists($r.Path)){ continue }   # already gone - it can't be the copy that stays
            if($left -lt 1){
                # Every copy was ticked: this one stays, and the others are compared with it.
                $failed+=('{0} (last copy - kept)' -f $r.Name); $left++
                if(-not $stayPrint){ try{ $stayPrint=Get-YumQuickFingerprint -Path $r.Path -Length ([IO.FileInfo]::new($r.Path).Length) }catch{} }
                continue
            }
            # 5.28.7: only a file that still matches the copy that stays is removed (it may have been edited since the search).
            if($stayPrint -and [IO.File]::Exists($r.Path)){ $same=$false; try{ $fi=[IO.FileInfo]::new($r.Path); $same=($fi.Length -eq [long]$r.Size -and (Get-YumQuickFingerprint -Path $r.Path -Length $fi.Length) -eq $stayPrint) }catch{}; if(-not $same){ $failed+=('{0} (changed since the search - kept)' -f $r.Name); continue } }
            try{ if($NoRecycleBin){ [IO.File]::Delete($r.Path) }elseif(-not (Move-YumToRecycleBin -Path $r.Path -Bytes ([long]$r.Size))){ $failed+=('{0} (removed for good - Windows could not keep a copy in the Recycle Bin)' -f $r.Name) }; $removed++; $freed+=[long]$r.Size }
            catch{ $failed+=('{0} ({1})' -f $r.Name,$_.Exception.Message) }
        }
    }
    return [pscustomobject]@{Removed=$removed;Freed=$freed;Failed=$failed}
}

# ------------------------------------------------------------------ 5.22.1: empty folders and broken shortcuts
# (Czkawka, the open-source cleaner, has both.) Only looked for; the ticked ones go to the Recycle Bin.

function Find-YumEmptyFolders {
    # Folders with no files anywhere inside (empty sub-folders count as empty). Skips Windows / program folders,
    # links, hidden or system folders, and anything named like a program's own data folder that may be refilled.
    param([Parameter(Mandatory=$true)][string]$Path,$Shared)
    $names=@(Get-YumDuplicateSkipNames)   # 5.28.7 (QA): the same skip list as the duplicate search
    $mine=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); foreach($u in @(Get-YumUserFolders)){ [void]$mine.Add($u.TrimEnd('\')) }
    $result=New-Object System.Collections.Generic.List[object]
    $walk=$null
    $walk={ param([IO.DirectoryInfo]$d,[int]$depth)
        # Returns $true when $d holds no files (recursively).
        if($Shared -and $Shared['Cancel']){ return $false }
        $empty=$true
        $here=@(); try{ $here=@($d.EnumerateFiles()) }catch{ return $false }
        if($here.Count){ $empty=$false }
        # A program or game unpacked here: its folders are its own - but never the folder you chose or your own folders (#48).
        if($depth -gt 0 -and -not $mine.Contains($d.FullName.TrimEnd('\')) -and (Test-YumUnpackedProgram -Files $here)){ return $false }
        $subs=@(); try{ $subs=@($d.EnumerateDirectories()) }catch{ return $false }
        $emptyKids=New-Object System.Collections.Generic.List[object]
        foreach($s in $subs){
            if($s.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Hidden)){ $empty=$false; continue }
            # App and developer folders (AppData, .cache, .vscode, node_modules...) are created and expected by programs - never offered.
            if((Test-YumDuplicateSkipFolder -Dir $s -Names $names) -or $s.Name -in '__pycache__','venv','.venv','Logs','logs','plugins','Plugins' -or $s.Name.StartsWith('.')){ $empty=$false; continue }
            if(& $walk $s ($depth+1)){ $emptyKids.Add($s) }else{ $empty=$false }
        }
        if($Shared){ $Shared.Files=[int]$Shared.Files+1 }
        if(-not $empty -or $depth -eq 0){ foreach($k in $emptyKids){ $result.Add([pscustomobject]@{Kind='Empty folder';Path=$k.FullName;Name=$k.Name;Folder=$k.Parent.FullName;Detail='no files inside';Modified=$k.LastWriteTime.ToString('yyyy-MM-dd')}) } }
        return $empty
    }
    [void](& $walk ([IO.DirectoryInfo]::new($Path)) 0)
    return $result.ToArray()
}

function Test-YumBrokenShortcut {
    # $true when a .lnk points at a local file or folder that is gone. Shortcuts to Store apps, web pages, network
    # paths or drives that are not plugged in are never called broken.
    param([string]$Target)
    if([string]::IsNullOrWhiteSpace($Target)){ return $false }
    if($Target -notmatch '^[A-Za-z]:\\'){ return $false }
    $root=[IO.Path]::GetPathRoot($Target); try{ $di=[IO.DriveInfo]::new($root); if($di.DriveType -notin 'Fixed' -or -not $di.IsReady){ return $false } }catch{ return $false }
    return -not ([IO.File]::Exists($Target) -or [IO.Directory]::Exists($Target))
}

function Find-YumBrokenShortcuts {
    # Desktop and Start menu shortcuts (yours and all users') whose program is gone.
    param([string[]]$Folders)
    if(-not $Folders){ $Folders=@([Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('CommonDesktopDirectory'),[Environment]::GetFolderPath('Programs'),[Environment]::GetFolderPath('CommonPrograms')) }
    $sh=New-Object -ComObject WScript.Shell
    $out=New-Object System.Collections.Generic.List[object]
    foreach($f in @($Folders | Where-Object { $_ -and [IO.Directory]::Exists($_) } | Select-Object -Unique)){
        foreach($l in @(Get-ChildItem -LiteralPath $f -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue)){
            $tgt=''; try{ $tgt=[string]$sh.CreateShortcut($l.FullName).TargetPath }catch{}
            if(Test-YumBrokenShortcut -Target $tgt){ $out.Add([pscustomobject]@{Kind='Broken shortcut';Path=$l.FullName;Name=$l.BaseName;Folder=$l.DirectoryName;Detail=('points to {0} - not there any more' -f $tgt);Modified=$l.LastWriteTime.ToString('yyyy-MM-dd')}) }
        }
    }
    return $out.ToArray()
}

function Remove-YumTidyItems {
    # Ticked empty folders / broken shortcuts -> Recycle Bin. A folder that has files again is skipped.
    param([object[]]$Rows,[switch]$NoRecycleBin)
    $done=0; $failed=@()
    foreach($r in @($Rows | Where-Object { [bool]$_.Selected } | Sort-Object { ([string]$_.Path).Length } -Descending)){
        try{
            if($r.Kind -eq 'Empty folder'){
                if(-not [IO.Directory]::Exists($r.Path)){ continue }
                if(@([IO.Directory]::EnumerateFiles($r.Path,'*','AllDirectories')).Count){ $failed+=('{0} (has files now)' -f $r.Name); continue }
                if($NoRecycleBin){ [IO.Directory]::Delete($r.Path,$true) }elseif(-not (Move-YumToRecycleBin -Path $r.Path)){ $failed+=('{0} (removed for good - Windows could not keep a copy in the Recycle Bin)' -f $r.Name) }
            } else {
                if(-not [IO.File]::Exists($r.Path)){ continue }
                if($NoRecycleBin){ [IO.File]::Delete($r.Path) }elseif(-not (Move-YumToRecycleBin -Path $r.Path)){ $failed+=('{0} (removed for good - Windows could not keep a copy in the Recycle Bin)' -f $r.Name) }
            }
            $done++
        }catch{ $failed+=('{0} ({1})' -f $r.Name,$_.Exception.Message) }
    }
    return [pscustomobject]@{Removed=$done;Failed=$failed}
}