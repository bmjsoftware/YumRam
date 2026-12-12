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

function Find-YumDuplicateFiles {
    # Returns groups @{Size;Hash;Wasted;Files=@(@{Path;Name;Folder;Modified})} biggest waste first. $Shared (synchronized)
    # gets Phase / Files / Groups / Cancel for live progress.
    # 5.28.7: -Path takes several folders (the window's "Your folders"). Folders inside another one are walked once, and
    # every file and folder is visited once - the same file must never be offered as a copy of itself (removing the
    # "copy" would remove the only one).
    param([Parameter(Mandatory=$true)][string[]]$Path,[long]$MinBytes=1MB,$Shared)
    $skip=@($env:windir,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramData) | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLowerInvariant() }
    $bySize=@{}; $count=0
    $seenDirs=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $seenFiles=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $stack=New-Object System.Collections.Generic.Stack[string]
    foreach($p in @(Get-YumDistinctRoots -Path $Path)){ $stack.Push($p) }
    if($Shared){ $Shared.Phase='Listing files' }
    while($stack.Count){
        if($Shared -and $Shared['Cancel']){ break }
        $d=$stack.Pop()
        $di=$null; try{ $di=[IO.DirectoryInfo]::new($d) }catch{ continue }
        if(-not $seenDirs.Add($di.FullName.TrimEnd('\'))){ continue }
        try{
            foreach($sub in $di.EnumerateDirectories()){
                if($sub.Attributes -band [IO.FileAttributes]::ReparsePoint){ continue }
                if($skip -contains $sub.FullName.TrimEnd('\').ToLowerInvariant()){ continue }
                # 5.28.7: a whole drive can be searched, so program, game and app-data folders are skipped by name on
                # every drive too - games and programs ship identical files on purpose, and removing one breaks them.
                if($sub.Name -in '$Recycle.Bin','System Volume Information','node_modules','.git','AppData','Windows','Program Files','Program Files (x86)','ProgramData','WindowsApps','SteamLibrary','steamapps','XboxGames','Epic Games','GOG Games','Riot Games','$WinREAgent','Recovery','MSOCache'){ continue }
                $stack.Push($sub.FullName)
            }
            foreach($f in $di.EnumerateFiles()){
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
                # Refresh metadata before sorting: the filesystem is authoritative for creation timestamps.
                # A full-path tie-breaker makes the retained copy deterministic when timestamps have coarse resolution.
                $ordered=@($e.Value | ForEach-Object { $_.Refresh(); $_ } | Sort-Object @{Expression={ [long]$_.CreationTimeUtc.Ticks };Ascending=$true},@{Expression={ [string]$_.FullName };Ascending=$true})
                $files=@($ordered | ForEach-Object { [pscustomobject]@{Path=$_.FullName;Name=$_.Name;Folder=$_.DirectoryName;Modified=$_.LastWriteTime.ToString('yyyy-MM-dd');Size=[long]$_.Length} })
                $groups.Add([pscustomobject]@{Size=[long]$c.Key;Hash=[string]$e.Key;Wasted=[long]$c.Key*($files.Count-1);Files=$files})
            }
        }
        if($Shared){ $Shared.Done=[int]$Shared.Done+1; $Shared.Groups=$groups.Count }
    }
    return @($groups | Sort-Object Wasted -Descending)
}

function ConvertTo-YumDuplicateRows {
    # Flat list for the screen: each copy with its group (all but the oldest ticked). GroupName is the group's heading,
    # e.g. "3 copies of photo.jpg - 2.0 MB each - 4.0 MB can be freed".
    param([object[]]$Groups)
    $rows=New-Object System.Collections.Generic.List[object]; $g=0
    foreach($grp in $Groups){
        $g++
        $i=0; $n=@($grp.Files).Count
        $head=('{0} copies of {1}  -  {2} each  -  {3} can be freed' -f $n,[string]@($grp.Files)[0].Name,(Format-YumBytes ([double]$grp.Size)),(Format-YumBytes ([double]$grp.Size*($n-1))))
        foreach($f in $grp.Files){
            $rows.Add([pscustomobject]@{Group=$g;GroupName=$head;Key=$f.Path;Path=$f.Path;Name=$f.Name;Folder=$f.Folder;Modified=$f.Modified;Size=$f.Size;SizeText=(Format-YumBytes ([double]$f.Size));Keep=($i -eq 0);Selected=($i -gt 0);Pickable=$true;Note=$(if($i -eq 0){'Oldest - stays'}else{'Newer copy'})})
            $i++
        }
    }
    return $rows.ToArray()
}

function Remove-YumDuplicateCopies {
    # Ticked copies -> Recycle Bin. Refuses to remove every copy of a group. Returns @{Removed;Freed;Failed}.
    param([object[]]$Rows,[switch]$NoRecycleBin)   # -NoRecycleBin: tests only (temp files)
    $removed=0; $freed=[long]0; $failed=@()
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
    $skip=@($env:windir,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramData) | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\').ToLowerInvariant() }
    $result=New-Object System.Collections.Generic.List[object]
    $walk=$null
    $walk={ param([IO.DirectoryInfo]$d,[int]$depth)
        # Returns $true when $d holds no files (recursively).
        if($Shared -and $Shared['Cancel']){ return $false }
        $empty=$true
        try{ foreach($f in $d.EnumerateFiles()){ $empty=$false; break } }catch{ return $false }
        $subs=@(); try{ $subs=@($d.EnumerateDirectories()) }catch{ return $false }
        $emptyKids=New-Object System.Collections.Generic.List[object]
        foreach($s in $subs){
            if($s.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Hidden)){ $empty=$false; continue }
            # App and developer folders (AppData, .cache, .vscode, node_modules...) are created and expected by programs - never offered.
            if($skip -contains $s.FullName.TrimEnd('\').ToLowerInvariant() -or $s.Name -in 'AppData','node_modules','$Recycle.Bin','System Volume Information','__pycache__','venv','.venv' -or $s.Name.StartsWith('.')){ $empty=$false; continue }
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
    $root=[IO.Path]::GetPathRoot($Target); try{ $di=[IO.DriveInfo]::new($root); if(-not $di.IsReady -or $di.DriveType -notin 'Fixed'){ return $false } }catch{ return $false }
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