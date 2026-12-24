#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }   # 5.15.9: compiled-helper cache
# 5.15.2 (user request: "automatic disk clean up like BleachBit / CCleaner, and WinDirStat"). Two tools:
#  1. Junk cleanup: only well-known cache / temp folders that programs and Windows rebuild by themselves. Never
#     cookies, passwords, history, documents, downloads or anything a person made. Every category shows its size
#     first; nothing is deleted without a click (or the opt-in weekly automatic clean of the safest categories).
#  2. "What's using my disk": biggest folders (drill down) and biggest files, like WinDirStat / WizTree.
# Safety rules in the walker: never follow junctions / symbolic links (reparse points), skip files in use,
# honour a minimum age (e.g. temp files must be a day old), stay inside the category's own folders.

function Initialize-YumDiskWalkType {
    if('YumDiskWalk' -as [type]){return}
    Add-YumCompiledType -TypeName 'YumDiskWalk' -Source @'
using System; using System.IO; using System.Collections.Generic;
public static class YumDiskWalk {
    public sealed class Result { public long Bytes; public long Files; public long Skipped; public long Deleted; public long Freed; public List<string> DeletedPaths = new List<string>(); }
    static bool Match(string name, string[] patterns) {
        if (patterns == null || patterns.Length == 0) return true;
        foreach (var p in patterns) { if (string.IsNullOrEmpty(p) || p == "*") return true;
            if (p == "*.") { if (name.IndexOf('.') < 0) return true; continue; }   // 5.29.3: names without any ending
            if (p.StartsWith("*") && p.EndsWith("*") && p.Length > 2) { if (name.IndexOf(p.Substring(1, p.Length - 2), StringComparison.OrdinalIgnoreCase) >= 0) return true; }
            else if (p.StartsWith("*")) { if (name.EndsWith(p.Substring(1), StringComparison.OrdinalIgnoreCase)) return true; }
            else if (p.EndsWith("*")) { if (name.StartsWith(p.Substring(0, p.Length - 1), StringComparison.OrdinalIgnoreCase)) return true; }
            else if (string.Equals(name, p, StringComparison.OrdinalIgnoreCase)) return true; }
        return false;
    }
    // Measure or clean one root. minAge: files written more recently are left alone. Directories that are
    // reparse points (junctions, symlinks) are never entered, so cleaning can never leave the folder.
    public static Result Walk(string root, string[] patterns, double minAgeHours, bool delete) { return WalkEx(root, patterns, minAgeHours, delete, null, null); }
    // 5.15.3: skipExt = file types never touched here (documents a person may have opened from an e-mail or a zip);
    // skipDirPrefix = folder names never entered (e.g. "Temp1_" = files Windows unpacked when you opened a zip).
    public static Result WalkEx(string root, string[] patterns, double minAgeHours, bool delete, string[] skipExt, string[] skipDirPrefix) { return WalkEx(root, patterns, minAgeHours, delete, skipExt, skipDirPrefix, false); }
    // 5.29.3 (Q-050): anyDate = a file also counts as recent when it was added to the folder or opened after the cutoff. An old
    // document unpacked or opened today keeps its old "last changed" date.
    public static Result WalkEx(string root, string[] patterns, double minAgeHours, bool delete, string[] skipExt, string[] skipDirPrefix, bool anyDate) {
        var r = new Result();
        if (string.IsNullOrEmpty(root) || !Directory.Exists(root)) return r;
        if ((File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0) return r;   // 5.29.3: the folder itself is a link: what is behind it isn't ours to clean
        DateTime cutoff = DateTime.UtcNow.AddHours(-minAgeHours);
        var stack = new Stack<DirectoryInfo>(); stack.Push(new DirectoryInfo(root));
        var dirs = new List<DirectoryInfo>();
        while (stack.Count > 0) {
            var d = stack.Pop();
            FileSystemInfo[] items;
            try { items = d.GetFileSystemInfos(); } catch { r.Skipped++; continue; }
            foreach (var it in items) {
                try {
                    if ((it.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    var sub = it as DirectoryInfo;
                    if (sub != null) {
                        bool skipDir = false;
                        if (skipDirPrefix != null) foreach (var sp in skipDirPrefix) if (!string.IsNullOrEmpty(sp) && sub.Name.StartsWith(sp, StringComparison.OrdinalIgnoreCase)) { skipDir = true; break; }
                        if (!skipDir) { stack.Push(sub); dirs.Add(sub); }
                        continue;
                    }
                    var f = (FileInfo)it;
                    if (!Match(f.Name, patterns)) continue;
                    if (skipExt != null) { bool keep = false; foreach (var x in skipExt) if (!string.IsNullOrEmpty(x) && f.Name.EndsWith(x, StringComparison.OrdinalIgnoreCase)) { keep = true; break; } if (keep) continue; }
                    if (f.LastWriteTimeUtc > cutoff) continue;
                    if (anyDate) { f.Refresh(); if (!f.Exists || f.LastWriteTimeUtc > cutoff || f.CreationTimeUtc > cutoff || f.LastAccessTimeUtc > cutoff) continue; }   // Refresh: the folder's own list can show an old "last opened"
                    r.Bytes += f.Length; r.Files++;
                    if (delete) {
                        // 5.15.3 test on a real PC: Windows lets you delete a file another program still has open (e.g. Chrome's
                        // cache, Explorer's thumbnails); it only disappears - and frees space - when that program closes.
                        // YUMRAM reported 1.7 GB while the drive gained 1.2 GB. Now a file is deleted only if nothing has it
                        // open (exclusive open succeeds); otherwise it is skipped as "in use", so the number is honest and
                        // running programs are left alone.
                        try {
                            if ((f.Attributes & FileAttributes.ReadOnly) != 0) f.Attributes = FileAttributes.Normal;
                            long len = f.Length;
                            using (var probe = new FileStream(f.FullName, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { }
                            f.Delete(); r.Deleted++; r.Freed += len; if (r.DeletedPaths.Count < 50000) r.DeletedPaths.Add(f.FullName + "\t" + len);
                        }
                        catch { r.Skipped++; }
                    }
                } catch { r.Skipped++; }
            }
        }
        // 5.27.4: an empty folder goes only if it was created before the cutoff too. A program that just made a
        // working folder (still empty) must keep it - the old rule removed a folder made seconds earlier.
        if (delete) { dirs.Reverse(); foreach (var d in dirs) { try { d.Refresh(); if (d.Exists && d.CreationTimeUtc <= cutoff && d.GetFileSystemInfos().Length == 0) d.Delete(); } catch { } } }
        return r;
    }
    public sealed class Entry { public string Name; public string Path; public long Bytes; public long Files; public bool IsFolder; public DateTime Modified; public bool Private; public long Denied; }   // 5.28.8: Private = Windows did not let YUMRAM open this folder; Denied = folders inside it it could not open
    public sealed class Usage { public List<Entry> Folders = new List<Entry>(); public List<Entry> TopFiles = new List<Entry>(); public long Bytes; public long Files; public long Denied; public bool Cancelled; public Dictionary<string,long> TypeBytes = new Dictionary<string,long>(); public Dictionary<string,long> TypeFiles = new Dictionary<string,long>(); }
    // 5.28.8 (What's using this drive): live counters for the window and a Stop that ends the walk between files.
    public sealed class Progress { public volatile bool Cancel; public long Files; public long Bytes; public volatile string Current = ""; }
    // 5.24.0 (TreeSize-style "what kind of files"): every measured file is counted under one plain kind.
    static readonly Dictionary<string,string> Kinds = BuildKinds();
    static Dictionary<string,string> BuildKinds() {
        var k = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        Action<string,string> add = (kind, exts) => { foreach (var e in exts.Split(' ')) if (e.Length > 0) k["." + e] = kind; };
        add("Videos", "mp4 mkv avi mov wmv webm m4v mpg mpeg ts m2ts flv 3gp");
        add("Pictures", "jpg jpeg png gif bmp webp heic heif tif tiff raw cr2 cr3 nef arw dng psd svg ico");
        add("Music & audio", "mp3 flac wav m4a aac ogg opus wma aiff");
        add("Documents", "pdf doc docx xls xlsx ppt pptx odt ods odp rtf txt csv md epub one pst ost");
        add("Archives & downloads", "zip rar 7z tar gz bz2 xz cab");
        add("Installers & disk images", "msi msix msixbundle appx iso img vhd vhdx vmdk wim esd");
        add("Programs", "exe dll sys ocx drv mui");
        add("Game data", "pak vpk bsa ba2 ucas utoc bundle assets resource bank wem forge pck rpf big dat arc");
        add("Code & developer", "cs ps1 js ts py java class jar obj pdb lib ilk node map json xml yml yaml h cpp c go rs");
        return k;
    }
    public static string KindOf(string extension) { string kind; return Kinds.TryGetValue(extension ?? "", out kind) ? kind : "Other"; }
    static void Tally(Usage u, FileInfo f) {
        string kind; if (!Kinds.TryGetValue(f.Extension ?? "", out kind)) kind = "Other";
        long v; u.TypeBytes.TryGetValue(kind, out v); u.TypeBytes[kind] = v + f.Length;
        u.TypeFiles.TryGetValue(kind, out v); u.TypeFiles[kind] = v + 1;
    }
    // What's using a folder: size of each direct child (recursive) and the biggest files anywhere below.
    public static Usage Analyze(string root, int topFiles) { return Analyze(root, topFiles, null); }
    public static Usage Analyze(string root, int topFiles, Progress p) {
        var u = new Usage();
        if (string.IsNullOrEmpty(root) || !Directory.Exists(root)) return u;
        var top = new List<Entry>();
        long minTop = 0;
        Action<FileInfo> consider = (f) => {
            Tally(u, f);
            if (p != null) { System.Threading.Interlocked.Increment(ref p.Files); System.Threading.Interlocked.Add(ref p.Bytes, f.Length); }
            if (top.Count < topFiles || f.Length > minTop) {
                top.Add(new Entry { Name = f.Name, Path = f.FullName, Bytes = f.Length, Files = 1, Modified = f.LastWriteTime });
                if (top.Count > topFiles * 2) { top.Sort((a, b) => b.Bytes.CompareTo(a.Bytes)); top.RemoveRange(topFiles, top.Count - topFiles); }
                if (top.Count >= topFiles) { long m = long.MaxValue; foreach (var e in top) if (e.Bytes < m) m = e.Bytes; minTop = m; }
            }
        };
        FileSystemInfo[] first;
        try { first = new DirectoryInfo(root).GetFileSystemInfos(); } catch { u.Denied++; return u; }
        var loose = new Entry { Name = "(files directly in this folder)", Path = root, IsFolder = false };
        foreach (var it in first) {
            if (p != null && p.Cancel) { u.Cancelled = true; break; }
            try {
                if ((it.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                var dir = it as DirectoryInfo;
                if (dir == null) { var f = (FileInfo)it; loose.Bytes += f.Length; loose.Files++; consider(f); continue; }
                var e = new Entry { Name = dir.Name, Path = dir.FullName, IsFolder = true, Modified = dir.LastWriteTime };
                if (p != null) p.Current = dir.FullName;
                var stack = new Stack<DirectoryInfo>(); stack.Push(dir);
                while (stack.Count > 0) {
                    if (p != null && p.Cancel) { u.Cancelled = true; break; }
                    var d = stack.Pop(); FileSystemInfo[] items;
                    try { items = d.GetFileSystemInfos(); } catch { u.Denied++; e.Denied++; if (d == dir) e.Private = true; continue; }
                    foreach (var x in items) {
                        try {
                            if ((x.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                            var sd = x as DirectoryInfo; if (sd != null) { stack.Push(sd); continue; }
                            var f = (FileInfo)x; e.Bytes += f.Length; e.Files++; consider(f);
                        } catch { u.Denied++; }
                    }
                }
                u.Folders.Add(e);
            } catch { u.Denied++; }
        }
        if (loose.Files > 0) u.Folders.Add(loose);
        u.Folders.Sort((a, b) => a.Private != b.Private ? (a.Private ? 1 : -1) : b.Bytes.CompareTo(a.Bytes));   // private folders last
        top.Sort((a, b) => b.Bytes.CompareTo(a.Bytes)); if (top.Count > topFiles) top.RemoveRange(topFiles, top.Count - topFiles);
        u.TopFiles = top;
        foreach (var e in u.Folders) { u.Bytes += e.Bytes; u.Files += e.Files; }
        return u;
    }
}
'@
}

# 5.15.3 (user: "how do you know you're not deleting important things?"): files a person may have opened straight
# from an e-mail or a zip land in Temp. These types and Windows' "opened from a zip" folders are never touched there.
$script:YumTempKeepExt=@('.doc','.docx','.docm','.xls','.xlsx','.xlsm','.ppt','.pptx','.pdf','.odt','.ods','.odp','.rtf','.csv','.txt','.md','.psd','.ai','.indd','.blend','.dwg','.jpg','.jpeg','.png','.heic','.gif','.bmp','.tif','.tiff','.raw','.cr2','.nef','.mp4','.mov','.mkv','.avi','.mp3','.wav','.flac','.m4a','.zip','.rar','.7z','.eml','.msg','.vcf','.ics','.kdbx','.key','.pem','.pfx')
$script:YumTempKeepDirs=@('Temp1_','Temp2_','Temp3_','Rar$','7z','.git')
# 5.29.3 (Q-050): the list above can never be complete: .webp, .svg, .webm, .html, .iso and others were missing and were deleted
# for good. So it is the other way round now: in a Temp folder only the types programs leave behind are deleted, and every
# other type stays, also a file without any ending (README, LICENSE, or something a person saved that way). The list above
# stays as a second check.
$script:YumTempCleanTypes=@('*.tmp','*.temp','*.log','*.etl','*.dmp','*.mdmp','*.hdmp','*.cache','*.pma','*.cvr','*.ses','*.cab','*.msi','*.msp','*.mst','*.msix','*.msixbundle','*.appx','*.appxbundle','*.exe','*.dll','*.ocx','*.sys','*.mui','*.cat','*.node','*.pyd','*.pyc')

function Get-YumCleanupFolderProblem {
    # 5.29.3: may cleaning start in this folder? $null = yes. Otherwise why not (Link, Drive or Other) and where a
    # link leads. Somebody who moved, for example, the crash dump folder to another drive with a link would lose what else is
    # behind it. So never in a folder that is a link, and never on a whole drive. As administrator no folder on the way may be a
    # link either, up to the ones only an administrator can replace.
    param([string]$Path,[bool]$Elevated=$false,
        [string[]]$Bases=@('UserProfile','Windows','CommonApplicationData','ProgramFiles','ProgramFilesX86' | ForEach-Object { [Environment]::GetFolderPath($_) }))   # Windows' own answer, not a variable
    $no={ param([string]$Why,[string]$Target='') [pscustomobject]@{Why=$Why;Target=$Target} }
    $leads={ param([string]$Link,[string]$Rest)   # empty when Windows doesn't say
        try{ $t=[string]@((Get-Item -LiteralPath $Link -Force -ErrorAction Stop).Target)[0]; if($t -match '^[A-Za-z]:\\|^\\\\[^\\]+\\'){ return ($t.TrimEnd('\')+$Rest) } }catch{}; return '' }
    try{
        if($Path -match '^[A-Za-z]:$'){ return (& $no 'Drive') }   # "C:" alone is whatever folder a program is in at that moment
        if($Path -notmatch '^([A-Za-z]:)?\\'){ return (& $no 'Other') }
        $p=[IO.Path]::GetFullPath($Path).TrimEnd('\')
        if($p -match '^[A-Za-z]:$' -or $p -match '^\\\\[^\\]+\\[^\\]+$'){ return (& $no 'Drive') }
        if(-not [IO.Directory]::Exists($p)){ return $null }   # nothing there, nothing to lose
        if([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint){ return (& $no 'Link' (& $leads $p '')) }
        if($Elevated){
            $stop=@($Bases | Where-Object { $_ } | ForEach-Object { ([string]$_).TrimEnd('\') })
            for($d=[IO.Path]::GetDirectoryName($p);$d -and $stop -notcontains $d -and [IO.Path]::GetDirectoryName($d);$d=[IO.Path]::GetDirectoryName($d)){
                if([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint){ return (& $no 'Link' (& $leads $d $p.Substring($d.Length))) }
            }
        }
        return $null
    }catch{ return (& $no 'Other') }
}
function Test-YumCleanupFolder { return ($null -eq (Get-YumCleanupFolderProblem @args)) }
function Test-YumTempFolderName {
    # 5.29.3: Windows' TEMP setting can point anywhere, also at a drive or a folder with other things. It counts as a Temp folder
    # only when a folder on its path is called that (Temp, tmp, WinTemp, Temporary files...).
    param([string]$Path)
    foreach($part in @(([string]$Path).TrimEnd('\') -split '\\' | Select-Object -Skip 1)){ if($part -match '(?i)^((.*[\W_\d])?te?mp([\W_\d].*)?|(win|windows|my|user)te?mp|te?mpfiles|temporary([\W_].*)?)$'){ return $true } }
    return $false
}
function Select-YumCleanupFolders {
    # Takes the folders out of each category where cleaning may not start. They are kept in LeftAlone, so the page can say so.
    # Downloads (TopOnly) stays: a moved Downloads folder is still the person's Downloads, and its files go to the Recycle Bin.
    param($Categories)
    $admin=$false; try{ $admin=Test-YumIsElevated }catch{}
    foreach($c in @($Categories)){
        $top=($null -ne $c.PSObject.Properties['TopOnly'] -and [bool]$c.TopOnly); $ok=@(); $not=@()
        foreach($r in @($c.Roots | Where-Object { $_ })){
            $why=$(if($top){ $null }else{ Get-YumCleanupFolderProblem -Path ([string]$r) -Elevated $admin })
            if($null -eq $why -and $c.Key -eq 'UserTemp' -and -not (Test-YumTempFolderName -Path ([string]$r))){ $why=[pscustomobject]@{Why='Name';Target=''} }
            if($null -eq $why){ $ok+=[string]$r }elseif([IO.Directory]::Exists([string]$r)){ $not+=[pscustomobject]@{Folder=[string]$r;Why=[string]$why.Why;Target=[string]$why.Target} }
        }
        $c.Roots=$ok; $c | Add-Member -NotePropertyName LeftAlone -NotePropertyValue $not -Force
        $c
    }
}
function Get-YumLeftAloneText {
    # For the right side of the page, under "What is it?" (words: QA).
    param($Items)
    $say=@(foreach($x in @($Items | Where-Object { $null -ne $_ })){
        $t='YUMRAM leaves this folder alone: '+[string]$x.Folder
        $t+=$(switch([string]$x.Why){
            'Link'  { "`nIt, or a folder above it, is a link to another place. Files of your own may be there."; if([string]$x.Target){ ' It leads to {0}.' -f $x.Target } }
            'Drive' { "`nIt's a whole drive." }
            'Name'  { "`nWindows uses it for temporary files, but its name doesn't show that. Files of your own may be there." }
        }) -join ''
        $t
    })
    if(-not $say.Count){ return '' }
    return (($say -join "`n`n")+"`n`nIf you want to clean it, open the folder and delete what you don't need yourself.")
}
function Get-YumLeftAloneNote {
    # For "Last clean", the log and the list of deleted files. Empty when nothing was left alone.
    param($Items)
    $f=@(@($Items) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.Folder })
    if($f.Count){ return ('left alone: {0}' -f ($f -join '; ')) }; return ''
}
function Get-YumDiskJunkCategories {
    # 5.22.1: more app caches, from BleachBit's open-source cleaner definitions (Windows paths, caches and logs only -
    # never messages, logins, recordings, documents or settings). Wildcard folders are expanded here.
    $moreApps=@((Join-Path $env:APPDATA 'Slack\Cache'),(Join-Path $env:APPDATA 'Slack\Code Cache'),(Join-Path $env:APPDATA 'Slack\GPUCache'),
        (Join-Path $env:APPDATA 'Claude\Cache'),(Join-Path $env:APPDATA 'Claude\Code Cache'),(Join-Path $env:APPDATA 'Claude\GPUCache'),
        (Join-Path $env:USERPROFILE 'AppData\LocalLow\Sun\Java\Deployment\cache'),(Join-Path $env:APPDATA 'Sun\Java\Deployment\cache'),
        (Join-Path $env:APPDATA 'vlc\art'),(Join-Path $env:APPDATA 'Zoom\logs'),(Join-Path $env:LOCALAPPDATA 'Microsoft\Office\OffDiag'),
        (Join-Path $env:LOCALAPPDATA 'Battle.net\BrowserCaches'),(Join-Path $env:ProgramData 'GOG.com\Galaxy\webcache'))   # 5.27.7: game launchers' web caches (never GOG's support folder)
    # Store (MSIX) copy of the Claude app keeps its Electron caches inside its package folder.
    try{ foreach($pk in [IO.Directory]::GetDirectories((Join-Path $env:LOCALAPPDATA 'Packages'),'Claude_*')){ foreach($sub in 'Cache','Code Cache','GPUCache'){ $x=Join-Path $pk ('LocalCache\Roaming\Claude\'+$sub); if([IO.Directory]::Exists($x)){ $moreApps+=$x } } } }catch{}
    foreach($pat in @((Join-Path $env:LOCALAPPDATA 'Adobe\Acrobat'),(Join-Path $env:APPDATA 'GIMP'))){
        try{ if([IO.Directory]::Exists($pat)){ foreach($v in [IO.Directory]::GetDirectories($pat)){ foreach($sub in 'Cache','tmp'){ $x=Join-Path $v $sub; if([IO.Directory]::Exists($x)){ $moreApps+=$x } } } } }catch{}
    }    # Every location is a cache or leftover that Windows or the program recreates. Advice: Clean = safe for
    # everyone; YourCall = safe, but with a small side effect explained in Effect.
    $la=$env:LOCALAPPDATA; $win=$env:windir; $pd=$env:ProgramData
    $chromium=@()
    foreach($b in @(@('Google Chrome','Google\Chrome\User Data'),@('Microsoft Edge','Microsoft\Edge\User Data'),@('Brave','BraveSoftware\Brave-Browser\User Data'),@('Vivaldi','Vivaldi\User Data'),@('Opera','..\Roaming\Opera Software\Opera Stable'),@('Opera GX','..\Roaming\Opera Software\Opera GX Stable'))){
        $base=[IO.Path]::GetFullPath((Join-Path $la $b[1]))
        if(-not (Test-Path -LiteralPath $base)){continue}
        # .NET, not Get-ChildItem: on Chrome's folder Get-ChildItem stopped at a locked sub-folder and returned 3 of 56.
        $sub=@(); try{ $sub=@([IO.Directory]::GetDirectories($base)) }catch{}
        $profiles=@($base)+@($sub | Where-Object { $n=[IO.Path]::GetFileName($_); $n -eq 'Default' -or $n -like 'Profile *' })
        foreach($p in $profiles){ foreach($c in 'Cache','Code Cache','GPUCache'){ $x=Join-Path $p $c; if(Test-Path -LiteralPath $x){ $chromium+=$x } } }
    }
    $firefox=@(); try{ $ff=Join-Path $la 'Mozilla\Firefox\Profiles'; if([IO.Directory]::Exists($ff)){ $firefox=@([IO.Directory]::GetDirectories($ff) | ForEach-Object { Join-Path $_ 'cache2' }) } }catch{}
    # 5.15.8 (user: "more can be done with disk cleaning"; measured on the test PC: ~990 MB more, all re-creatable).
    $steam=@(); try{ $sp=[string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction Stop).SteamPath; if($sp -and [IO.File]::Exists((Join-Path $sp 'steam.exe'))){ $sp=$sp.Replace('/','\'); $steam=@((Join-Path $sp 'logs'),(Join-Path $sp 'dumps')) } }catch{}
    $storeTemp=@(); try{ $pk=Join-Path $la 'Packages'; if([IO.Directory]::Exists($pk)){ foreach($p in [IO.Directory]::GetDirectories($pk)){ foreach($s in 'AC\Temp','AC\INetCache'){ $x=Join-Path $p $s; if([IO.Directory]::Exists($x)){ $storeTemp+=$x } } } } }catch{}
    $pf86=${env:ProgramFiles(x86)}; if(-not $pf86){ $pf86=$env:ProgramFiles }
    # 5.27.7: Android Studio keeps caches and logs per version (AndroidStudio2024.2 ...).
    $studio=@(); try{ $g=Join-Path $la 'Google'; if([IO.Directory]::Exists($g)){ foreach($v in [IO.Directory]::GetDirectories($g,'AndroidStudio*')){ foreach($s in 'caches','log'){ $x=Join-Path $v $s; if([IO.Directory]::Exists($x)){ $studio+=$x } } } } }catch{}
    $dl=Join-Path $env:USERPROFILE 'Downloads'; try{ $k=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction Stop; $p=[Environment]::ExpandEnvironmentVariables([string]$k.'{374DE290-123F-4565-9164-39C4925E467B}'); if($p -and [IO.Directory]::Exists($p)){ $dl=$p } }catch{}
    Select-YumCleanupFolders -Categories @(
        [pscustomobject]@{Key='UserTemp';Name='Temporary files (your account)';Advice='Clean';Admin=$false;Auto=$true;MinAgeHours=24;Patterns=@();SkipExt=$script:YumTempKeepExt;SkipDirs=$script:YumTempKeepDirs;Temp='*';Roots=@($env:TEMP)
            Why='Leftover files programs and installers put in your Temp folder and forgot to delete.';Effect='Nothing you will notice. Only file types that programs leave behind are deleted: .tmp and .log files, crash reports, installers and program files. Every other type stays, for example documents, pictures, videos, music, web pages and archives. Files changed or added in the last 24 hours stay too, and so do files in use and files unpacked when you opened a zip.'}
        [pscustomobject]@{Key='WindowsTemp';Name='Windows temporary files';Advice='Clean';Admin=$true;Auto=$true;MinAgeHours=24;Patterns=@();SkipExt=$script:YumTempKeepExt;SkipDirs=$script:YumTempKeepDirs;Temp='*';Roots=@((Join-Path $win 'Temp'))
            Why='Windows'' own temporary folder (updates, installers, services).';Effect='Nothing you will notice. The same rules as for your own Temp folder: only file types that programs leave behind, never files from the last 24 hours or files in use.'}
        [pscustomobject]@{Key='Browser';Name='Web browser caches';Advice='Clean';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@($chromium+$firefox)
            Why='Copies of pictures and scripts from websites (Chrome, Edge, Brave, Opera, Vivaldi, Firefox). Only the cache: never cookies, saved passwords, history or open tabs - you stay signed in.';Effect='Websites load a little slower the first time you visit them again. Close the browser first for the biggest result (files in use are skipped).'}
        [pscustomobject]@{Key='Thumbnails';Name='Picture preview cache (thumbnails)';Advice='Clean';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@('thumbcache_*','iconcache_*');Roots=@((Join-Path $la 'Microsoft\Windows\Explorer'))
            Why='Small previews of your pictures and videos that File Explorer saved.';Effect='Folders with many pictures show previews a bit slower once while Windows rebuilds them. The ones Explorer is using right now are skipped.'}
        [pscustomobject]@{Key='Shaders';Name='Game shader caches (DirectX, NVIDIA, AMD)';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@((Join-Path $la 'D3DSCache'),(Join-Path $la 'NVIDIA\DXCache'),(Join-Path $la 'NVIDIA\GLCache'),(Join-Path $la 'AMD\DxCache'),(Join-Path $la 'AMD\DxcCache'),(Join-Path $la 'AMD\GLCache'),(Join-Path $la 'AMD\VkCache'))
            Why='Graphics programs your games compiled and saved so they load faster.';Effect='Your call: games rebuild them, so the first minutes of the next game can stutter a little. Worth it when a driver update or a broken cache causes glitches.'}
        [pscustomobject]@{Key='Crash';Name='Crash dumps and error reports';Advice='Clean';Admin=$false;Auto=$true;MinAgeHours=168;Patterns=@();DumpsOnly=@('CrashDumps','Minidump','LiveKernelReports');Roots=@((Join-Path $la 'CrashDumps'),(Join-Path $la 'Microsoft\Windows\WER\ReportArchive'),(Join-Path $la 'Microsoft\Windows\WER\ReportQueue'),(Join-Path $pd 'Microsoft\Windows\WER\ReportArchive'),(Join-Path $pd 'Microsoft\Windows\WER\ReportQueue'),(Join-Path $win 'Minidump'),(Join-Path $win 'LiveKernelReports'))
            Why='Memory snapshots and reports saved when a program or Windows crashed.';Effect='Nothing, unless a support person asked you for a crash dump. Some need administrator.'}
        [pscustomobject]@{Key='Update';Name='Windows Update downloads';Advice='Clean';Admin=$true;Auto=$true;MinAgeHours=240;Patterns=@();Roots=@((Join-Path $win 'SoftwareDistribution\Download'))
            Why='Update files Windows already installed. Windows downloads again whatever it still needs.';Effect='Nothing you will notice. Only files older than 10 days, so an update in progress is never touched.'}
        [pscustomobject]@{Key='Delivery';Name='Delivery Optimization cache';Advice='Clean';Admin=$true;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@((Join-Path $win 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache'))
            Why='Pieces of Windows and Store updates kept to share with other PCs.';Effect='Nothing you will notice. Windows downloads again whatever it still needs. YUMRAM empties the folder itself.'}
        # 5.15.2 (user: "disk cleanup needs to be better, do research"): app caches, driver installer leftovers, old
        # Windows logs, and Windows' own deep clean-up (component store, old drivers, previous Windows) - the same tools
        # Microsoft documents for Disk Cleanup / DISM, never hand-deleting system folders.
        [pscustomobject]@{Key='AppCache';Name='App caches (Discord, Steam, Epic, Battle.net, GOG Galaxy, Teams, VS Code, Slack, Claude, Java, Adobe Reader, GIMP, VLC, Zoom, Office)';Advice='Clean';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@()
            Roots=@((Join-Path $env:APPDATA 'discord\Cache'),(Join-Path $env:APPDATA 'discord\Code Cache'),(Join-Path $env:APPDATA 'discord\GPUCache'),(Join-Path $la 'Steam\htmlcache\Cache'),(Join-Path $la 'Steam\htmlcache\Code Cache'),(Join-Path $la 'Steam\htmlcache\GPUCache'),(Join-Path $la 'EpicGamesLauncher\Saved\webcache'),(Join-Path $la 'EpicGamesLauncher\Saved\webcache_4430'),(Join-Path $la 'EpicGamesLauncher\Saved\webcache_4147'),(Join-Path $la 'Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView\Default\Cache'),(Join-Path $env:APPDATA 'Code\Cache'),(Join-Path $env:APPDATA 'Code\CachedData'),(Join-Path $env:APPDATA 'Code\Code Cache'),(Join-Path $env:APPDATA 'Microsoft\Teams\Cache'),(Join-Path $env:APPDATA 'Microsoft\Teams\Code Cache'),(Join-Path $env:APPDATA 'Microsoft\Teams\GPUCache'))+$steam+$moreApps
            Why='Web pictures and scripts these apps saved to open faster, plus Steam''s own log files and crash reports. Only caches: never your messages, logins, downloads, games, saves or settings. (Spotify is left out on purpose: its folder can hold the songs you downloaded for offline listening.)';Effect='The apps load things again the first time. Close the apps first for the biggest result; files in use are skipped.'}
        [pscustomobject]@{Key='StoreTemp';Name='Store app temporary files';Advice='Clean';Admin=$false;Auto=$false;MinAgeHours=24;Patterns=@();Temp='*\Temp';Roots=@($storeTemp)
            Why='Temporary files and web caches of apps from the Microsoft Store (Photos, Widgets, Xbox, Teams and others) - only their Temp and web-cache folders, never the apps'' data or settings.';Effect='Nothing you will notice. In the Temp folders only file types that programs leave behind are deleted. Files from the last 24 hours and files in use are skipped.'}
        [pscustomobject]@{Key='DevCaches';Name='Developer download caches (pip, NuGet, npm, pnpm, Yarn, Go, Android Studio, Docker Desktop)';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@()
            Roots=@(@((Join-Path $la 'pip\Cache'),(Join-Path $la 'NuGet\v3-cache'),(Join-Path $la 'NuGet\plugins-cache'),(Join-Path $la 'npm-cache'),(Join-Path $la 'pnpm-cache'),(Join-Path $la 'Yarn\Cache'),(Join-Path $la 'go-build'),
                (Join-Path $env:APPDATA 'Docker Desktop\Cache'),(Join-Path $env:APPDATA 'Docker Desktop\Code Cache'),(Join-Path $env:APPDATA 'Docker Desktop\GPUCache'))+$studio)
            Why='Copies of packages that programming tools downloaded, and Go''s build cache. Only download/build caches: never your projects, installed packages or the pnpm store your projects link to.';Effect='Your call: the next build or install downloads or compiles those packages again, so it is slower once. Only shown if you have these tools.'}
        [pscustomobject]@{Key='UpdaterDownloads';Name='Old app updater downloads (Edge, Chrome)';Advice='Clean';Admin=$true;Auto=$false;MinAgeHours=168;Patterns=@()
            Roots=@((Join-Path $pf86 'Microsoft\EdgeUpdate\Download'),(Join-Path $pf86 'Google\Update\Download'))
            Why='Installer copies Microsoft Edge''s and Google Chrome''s updaters downloaded for updates that are already installed.';Effect='Nothing you will notice. Only files older than 7 days, so an update in progress is never touched. The browsers themselves are not touched.'}
        [pscustomobject]@{Key='DriverSetup';Name='Graphics driver installer leftovers';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=24;Patterns=@()
            Roots=@((Join-Path $env:SystemDrive 'NVIDIA'),(Join-Path $env:SystemDrive 'AMD'),(Join-Path $pd 'NVIDIA Corporation\Downloader'))
            Why='Copies of NVIDIA / AMD driver installers that were unpacked or downloaded during driver updates (C:\NVIDIA, C:\AMD).';Effect='Your call: the installed driver is not touched. Use Open folder first - if you ever saved your own files in C:\AMD or C:\NVIDIA, do not clean this.'}
        [pscustomobject]@{Key='Logs';Name='Old Windows log files';Advice='Clean';Admin=$true;Auto=$true;MinAgeHours=720;Patterns=@('*.log','*.cab','*.etl')
            Roots=@((Join-Path $win 'Logs\CBS'),(Join-Path $win 'Logs\DISM'),(Join-Path $win 'Logs\MoSetup'),(Join-Path $win 'Panther\UnattendGC'),(Join-Path $win 'Logs\WindowsUpdate'),(Join-Path $win 'Panther\NewOs\Panther'),(Join-Path $pd 'Microsoft\Windows Defender\Support'))
            Why='Logs Windows writes while installing updates and features, Windows Update''s trace files, and Microsoft Defender''s own support logs.';Effect='Nothing you will notice. Only logs older than 30 days.'}
        # 5.27.7 (user: research more disk cleaners - BleachBit's windows_defender cleaner): the copy of the previous
        # virus list Defender keeps after each update. Never its quarantine, history or current virus list.
        [pscustomobject]@{Key='DefenderBackup';Name='Microsoft Defender: backup of the previous virus list';Advice='Clean';Admin=$true;Auto=$false;MinAgeHours=24;Patterns=@();Roots=@((Join-Path $pd 'Microsoft\Windows Defender\Definition Updates\Backup'))
            Why='After every virus-list update, Microsoft Defender keeps a copy of the previous list in case the new one has to be rolled back.';Effect='Nothing you will notice: your current virus list and protection are not touched, and Defender keeps a new copy at its next update. Files from the last 24 hours are kept.'}
        # 5.27.7 (Storage Sense, PC Manager, Czkawka: old downloads): installers you already ran. Only files directly in
        # Downloads (never inside a folder - an unzipped program keeps its .exe there), older than 30 days, and they go to
        # the Recycle Bin, not deleted for good.
        [pscustomobject]@{Key='OldInstallers';Name='Old installers in Downloads (to the Recycle Bin)';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=720;Patterns=@('*.exe','*.msi','*.msix','*.msixbundle','*.appx','*.appxbundle');Roots=@($dl);TopOnly=$true;Recycle=$true
            Why='Setup files (.exe, .msi, .msix) you downloaded more than 30 days ago - usually installers for programs that are already installed.';Effect='Your call: they go to the Recycle Bin, so you can put one back (the space comes free when the Recycle Bin is emptied). Only files directly in Downloads; programs inside folders (unzipped tools) are never touched. Use Open folder to look first.'}
        # 5.18.0 (owner: no cleaning by Windows' own tools): Windows' component-store and driver-store clean-up categories
        # are gone - the component store (WinSxS) and the driver store must never be cleaned by deleting files (that
        # breaks Windows Update and drivers), so YUMRAM leaves them alone instead of handing them to Windows.
        [pscustomobject]@{Key='PreviousWindows';Name='Previous Windows installation (Windows.old)';Advice='YourCall';Admin=$true;Auto=$false;MinAgeHours=0;Patterns=@();Owned=$true
            Roots=@((Join-Path $env:SystemDrive 'Windows.old'),(Join-Path $env:SystemDrive '$Windows.~BT'),(Join-Path $env:SystemDrive '$Windows.~WS'))
            Why='The copy of your old Windows kept after a big Windows upgrade, so you can go back, and the upgrade''s leftover download folders.';Effect='Your call: you can no longer go back to the previous Windows version. YUMRAM removes the folders itself (it takes ownership of the files Windows locked; links inside are never followed).'}
        # 5.27.3 (user: "disk cleanup for more than one drive"): game libraries and disk-check leftovers on every drive.
        [pscustomobject]@{Key='SteamLibraries';Name='Steam libraries on every drive: shader caches and temp files';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@(Get-YumSteamLibraryJunk)
            Why='Each Steam game library (on any drive) keeps compiled graphics shaders per game and temporary files from installs and updates. Found through Steam''s own list of libraries.';Effect='Your call: Steam builds the shaders again, so a game''s first start can take longer or stutter for a minute. Games, saves and settings are never touched. Let Steam finish its downloads and updates first.'}
        [pscustomobject]@{Key='DiskCheck';Name='Disk check fragments (FOUND.000) on every drive';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@(Get-YumDiskCheckFolders)
            Why='Pieces of broken files that Windows'' disk check (chkdsk) rescued after a crash or power cut, saved as FILE0000.CHK files in FOUND.000 folders at the top of a drive.';Effect='Your call: open the folder first if you lost something after a crash. Pieces of your files can be in there.'}
        [pscustomobject]@{Key='Recycle';Name='Recycle Bin';Advice='YourCall';Admin=$false;Auto=$false;MinAgeHours=0;Patterns=@();Roots=@(Get-YumRecycleBinFolders)
            Why='Files you deleted. They stay in the Recycle Bin until it is emptied.';Effect='Your call: emptying it is permanent - check there is nothing you still want first. YUMRAM empties your own Recycle Bin on every drive itself; other accounts'' are not touched. It is emptied first, so files another ticked category sends to the Recycle Bin in the same clean are kept there.'}
    )
}

function Initialize-YumOwnedDeleteType {
    # 5.18.0 (owner: "I don't want any functions to rely on Windows"): YUMRAM removes Windows.old and the upgrade
    # leftovers itself instead of Windows' Disk Cleanup. Those files belong to TrustedInstaller, so as administrator it
    # takes ownership of a file or folder only when deleting it fails, gives Administrators full control and deletes
    # it. Links (junctions) inside are removed as links - never followed - so it can never leave the folder.
    if('YumOwnedDelete' -as [type]){return}
    Add-YumCompiledType -TypeName 'YumOwnedDelete' -Source @'
using System; using System.IO; using System.Collections.Generic; using System.Runtime.InteropServices;
using System.Security.AccessControl; using System.Security.Principal;
public static class YumOwnedDelete {
    [DllImport("ntdll.dll")] static extern int RtlAdjustPrivilege(int privilege, bool enable, bool currentThread, out bool wasEnabled);
    public sealed class Result { public long Freed; public long Deleted; public long Skipped; public List<string> DeletedPaths = new List<string>(); }
    static bool privileges;
    static void EnablePrivileges() { if (privileges) return; bool w; RtlAdjustPrivilege(9, true, false, out w); RtlAdjustPrivilege(17, true, false, out w); RtlAdjustPrivilege(18, true, false, out w); privileges = true; }
    static readonly SecurityIdentifier Admins = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
    static void Unlock(FileSystemInfo item) {
        EnablePrivileges();
        try {
            var d = item as DirectoryInfo;
            if (d != null) {
                var o = new DirectorySecurity(); o.SetOwner(Admins); d.SetAccessControl(o);
                var s = d.GetAccessControl(); s.AddAccessRule(new FileSystemAccessRule(Admins, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow)); d.SetAccessControl(s);
            } else {
                var f = (FileInfo)item;
                var o = new FileSecurity(); o.SetOwner(Admins); f.SetAccessControl(o);
                var s = f.GetAccessControl(); s.AddAccessRule(new FileSystemAccessRule(Admins, FileSystemRights.FullControl, AccessControlType.Allow)); f.SetAccessControl(s);
            }
        } catch { }
        try { item.Attributes = FileAttributes.Normal; } catch { }
    }
    static FileSystemInfo[] List(DirectoryInfo d) {
        try { return d.GetFileSystemInfos(); } catch (UnauthorizedAccessException) { Unlock(d); try { return d.GetFileSystemInfos(); } catch { return null; } } catch { return null; }
    }
    public static Result Delete(string root, bool deleteRoot) {
        var r = new Result();
        if (string.IsNullOrEmpty(root) || !Directory.Exists(root)) return r;
        var top = new DirectoryInfo(root);
        if ((top.Attributes & FileAttributes.ReparsePoint) != 0) return r;
        var stack = new Stack<DirectoryInfo>(); stack.Push(top);
        var dirs = new List<DirectoryInfo>();
        while (stack.Count > 0) {
            var d = stack.Pop(); dirs.Add(d);
            var items = List(d); if (items == null) { r.Skipped++; continue; }
            foreach (var it in items) {
                if ((it.Attributes & FileAttributes.ReparsePoint) != 0) {
                    // A junction or link: remove the link itself, never what it points to.
                    try { if (it is DirectoryInfo) Directory.Delete(it.FullName, false); else it.Delete(); } catch { r.Skipped++; }
                    continue;
                }
                var sub = it as DirectoryInfo; if (sub != null) { stack.Push(sub); continue; }
                var f = (FileInfo)it; long len = 0; try { len = f.Length; } catch { }
                bool ok = false;
                try { if ((f.Attributes & FileAttributes.ReadOnly) != 0) f.Attributes = FileAttributes.Normal; f.Delete(); ok = true; }
                catch (UnauthorizedAccessException) { Unlock(f); try { f.Delete(); ok = true; } catch { } }
                catch { }
                if (ok) { r.Deleted++; r.Freed += len; if (r.DeletedPaths.Count < 50000) r.DeletedPaths.Add(f.FullName + "\t" + len); } else r.Skipped++;
            }
        }
        dirs.Reverse();
        foreach (var d in dirs) {
            if (!deleteRoot && string.Equals(d.FullName.TrimEnd('\\'), top.FullName.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) continue;
            try { d.Attributes = FileAttributes.Directory; d.Delete(false); } catch (UnauthorizedAccessException) { Unlock(d); try { d.Delete(false); } catch { } } catch { }
        }
        return r;
    }
}
'@
}

function Get-YumRecycleBinFolders {
    # 5.18.0: YUMRAM empties the Recycle Bin itself - your own folder in each drive's $Recycle.Bin (named after your
    # account's security ID). Other accounts' deleted files are never touched.
    $sid=''; try{ $sid=[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value }catch{}
    if(-not $sid){ return @() }
    @([IO.DriveInfo]::GetDrives() | Where-Object { try{ $_.DriveType -in 'Fixed','Removable' -and $_.IsReady }catch{$false} } | ForEach-Object { Join-Path $_.RootDirectory.FullName ('$Recycle.Bin\'+$sid) } | Where-Object { [IO.Directory]::Exists($_) })
}

function Get-YumDiskFullness {
    # 5.28.8 (QA, CEO group 6): one rule for "full" everywhere - Health, the Overview disk card and the drive lines. Under
    # 10% free is almost full (Bad), under 15% is getting full (Warning). Percent free is rounded DOWN for the words, so
    # 14.9% reads 14% and 9.9% reads 9% - the number never looks like the other state.
    param([double]$Free,[double]$Total)
    $pct=$(if($Total -gt 0){100.0*$Free/$Total}else{100.0})
    $state=$(if($pct -lt 10){'Bad'}elseif($pct -lt 15){'Warning'}else{'Good'})
    return [pscustomobject]@{PctFree=[int][math]::Floor($pct);Exact=$pct;State=$state;Word=$(switch($state){'Bad'{' - almost full'};'Warning'{' - getting full'};default{''}})}
}

function Get-YumLocalDrives {
    # 5.28.8 (owner: "it really only registars one drive usally os drive but shouldnt it do all"): every ready local drive
    # with a letter - C:, D:, ... (and USB drives with -Removable). Recovery and restore partitions have no letter, so
    # Windows never lists them here and they are never looked at.
    # The drive TYPE is checked before IsReady (QA): asking an offline network drive (a home NAS while away) or a CD/DVD
    # drive whether it is ready can stall for seconds or spin up the disc. A `subst` drive is only a folder of another
    # drive (Windows' QueryDosDevice names it \??\...): it is left out, so it is never named instead of the real drive
    # nor counted twice in "all drives together". Two real drives that happen to have the same sizes both stay (QA).
    # Tests: $script:YumTestDrives (finished rows, optional Subst=$true) or $script:YumTestDriveInfos (DriveInfo-like
    # objects, optional IsSubst=$true).
    param([switch]$Removable)
    $sys=([string]$env:SystemDrive).TrimEnd('\').ToUpperInvariant()
    $types=@('Fixed'); if($Removable){ $types+='Removable' }
    $src=@(); try{ $tv=Get-Variable -Name YumTestDrives -Scope Script -ValueOnly -ErrorAction Stop; if($null -ne $tv){ $src=@($tv) } }catch{}
    if(-not $src.Count){
        $raw=$null; try{ $raw=Get-Variable -Name YumTestDriveInfos -Scope Script -ValueOnly -ErrorAction Stop }catch{}
        if($null -eq $raw){ $raw=[IO.DriveInfo]::GetDrives() }
        $canAsk=$false; try{ Initialize-YumRecycleType; $canAsk=$true }catch{}
        $src=@(@($raw) | ForEach-Object { try{ if([string]$_.DriveType -in $types -and $_.IsReady){
            $sub=if($_.PSObject.Properties['IsSubst']){ [bool]$_.IsSubst }elseif($canAsk){ [YumRecycle]::IsSubst([string]$_.Name) }else{ $false }
            [pscustomobject]@{Letter=([string]$_.Name).TrimEnd('\');Label=[string]$_.VolumeLabel;Type=[string]$_.DriveType;Free=[long]$_.AvailableFreeSpace;Total=[long]$_.TotalSize;Subst=$sub} } }catch{} })
    }
    @($src | Where-Object { $_ -and [string]$_.Type -in $types -and [long]$_.Total -gt 0 -and [string]$_.Letter -match '^[A-Za-z]:$' -and -not ($_.PSObject.Properties['Subst'] -and [bool]$_.Subst) } | ForEach-Object {
        [pscustomobject]@{Letter=([string]$_.Letter).ToUpperInvariant();Label=[string]$_.Label;Type=[string]$_.Type;Free=[long]$_.Free;Total=[long]$_.Total;IsSystem=(([string]$_.Letter).ToUpperInvariant() -eq $sys)}
    } | Sort-Object @{e={-not $_.IsSystem}},Letter)
}

function Get-YumLocalDrivesFree {
    # Free bytes over every ready lettered drive (fixed and USB) - "space freed" after a cleanup counts all of them,
    # because the Recycle Bins of other drives are emptied too.
    $t=0L; foreach($d in @(Get-YumLocalDrives -Removable)){ $t+=[long]$d.Free }; return $t
}

function Get-YumFixedDriveRoots {
    # Every ready local drive (fixed or USB): C:\, D:\ … Network drives are left alone.
    @([IO.DriveInfo]::GetDrives() | Where-Object { try{ $_.DriveType -in 'Fixed','Removable' -and $_.IsReady }catch{$false} } | ForEach-Object { $_.RootDirectory.FullName })
}

function Get-YumSteamLibraries {
    # 5.27.3: every Steam library folder, from Steam's own steamapps\libraryfolders.vdf ("path" lines), on any drive.
    # Also used by Play with YUMRAM (Core\GameLaunch.ps1). A library on a drive that is not plugged in is skipped.
    if($script:Yum -and $script:Yum['TestSteamLibraries']){ return @($script:Yum['TestSteamLibraries']) }   # tests: temporary folders
    $steam=''
    try{ $steam=[string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction Stop).SteamPath }catch{}
    if(-not $steam){ $pf86=${env:ProgramFiles(x86)}; if($pf86){ $steam=Join-Path $pf86 'Steam' } }
    if(-not $steam){ return @() }
    $steam=$steam.Replace('/','\').TrimEnd('\')
    $libs=New-Object System.Collections.Generic.List[string]; [void]$libs.Add($steam)
    try{
        $vdf=Join-Path $steam 'steamapps\libraryfolders.vdf'
        if([IO.File]::Exists($vdf)){ foreach($m in [regex]::Matches([IO.File]::ReadAllText($vdf),'"path"\s+"([^"]+)"')){ [void]$libs.Add(($m.Groups[1].Value -replace '\\\\','\').TrimEnd('\')) } }
    }catch{}
    $seen=@{}
    @(foreach($l in $libs){ $k=$l.ToLowerInvariant(); if($seen.ContainsKey($k)){ continue }; $seen[$k]=$true; if([IO.Directory]::Exists([IO.Path]::Combine($l,'steamapps'))){ $l } })
}

function Get-YumSteamLibraryJunk {
    @(foreach($l in Get-YumSteamLibraries){ foreach($s in 'steamapps\shadercache','steamapps\temp','steamapps\workshop\temp'){ $p=[IO.Path]::Combine($l,$s); if([IO.Directory]::Exists($p)){ $p } } })
}

function Get-YumCleanupUndoText {
    # 5.28.8 (QA): "Can I undo it?" per category. It said "Nothing to undo... your own files are never in these folders"
    # for every category, also Windows.old (your previous Windows, with its copy of your old Documents), FOUND.000
    # (rescued pieces of your own files) and C:\AMD / C:\NVIDIA (top-level folders where people do save things).
    param([string]$Key)
    switch($Key){
        {$_ -in 'UserTemp','WindowsTemp','StoreTemp'} { return 'No, removing them is permanent. Programs make these files again when they need them. Documents, pictures and other types that could be your own stay. Programs and installers can go, so don''t keep your own in this folder.' }
        'Recycle'         { return 'No. Emptying the Recycle Bin is permanent.' }
        'OldInstallers'   { return 'Yes, until the Recycle Bin is emptied: the installers go there first, and you can put any of them back.' }
        'PreviousWindows' { return 'No. Once it is removed you can no longer go back to your previous Windows, and the copy of your old files it holds (for example the old Documents folder) is gone. Look inside it first if you are unsure.' }
        'DiskCheck'       { return 'No. These are pieces of your own files that disk check rescued after a crash. Open the folder first if you lost something. Removing them is permanent.' }
        'DriverSetup'     { return 'No, removing them is permanent. Windows does not need them (the installed driver is not touched), but they are ordinary folders: if you ever saved your own files in C:\AMD or C:\NVIDIA, open the folder first.' }
        default           { return 'No, removing them is permanent. These are copies and leftovers: Windows and your programs make new ones when they need them.' }
    }
}

function Get-YumDiskCheckFolders {
    # FOUND.000, FOUND.001 … at the top of each drive (chkdsk's rescued fragments).
    @(foreach($r in Get-YumFixedDriveRoots){ try{ foreach($d in [IO.Directory]::GetDirectories($r,'FOUND.*')){ if([IO.Path]::GetFileName($d) -match '^FOUND\.\d{3}$'){ $d } } }catch{} })
}

function Get-YumOpenCacheApps {
    # 5.15.3: programs that are open now and hold caches in the chosen categories (their files in use are skipped).
    param([string[]]$Keys)
    $map=@{
        Browser=@(@('chrome','Chrome'),@('msedge','Edge'),@('brave','Brave'),@('opera','Opera'),@('vivaldi','Vivaldi'),@('firefox','Firefox'))
        AppCache=@(@('slack','Slack'),@('claude','Claude'),@('Zoom','Zoom'),@('AcroRd32','Adobe Reader'),@('Acrobat','Adobe Acrobat'),@('vlc','VLC'),@('gimp-2.10','GIMP'),@('gimp-3.0','GIMP'),@('discord','Discord'),@('spotify','Spotify'),@('steamwebhelper','Steam'),@('Battle.net','Battle.net'),@('GalaxyClient','GOG Galaxy'),@('EpicGamesLauncher','Epic Games'),@('ms-teams','Teams'),@('Teams','Teams (classic)'),@('steam','Steam'),@('Code','VS Code'))
        DevCaches=@(@('node','Node.js'),@('dotnet','.NET'),@('pip','pip'),@('go','Go'),@('studio64','Android Studio'),@('Docker Desktop','Docker Desktop'))
        SteamLibraries=@(@('steam','Steam'))
    }
    $running=@{}; foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){ $running[$p.ProcessName.ToLowerInvariant()]=$true }
    $names=foreach($k in @($Keys)){ foreach($e in @($map[$k])){ if($null -ne $e -and $running.ContainsKey(([string]$e[0]).ToLowerInvariant())){ $e[1] } } }
    return @($names | Select-Object -Unique)
}

function Get-YumCleanupQuestionNote {
    # 5.29.3 (Q-050, Q-054): what the last question before a clean says about your own files, by what is ticked. It used to
    # promise "Your own files are never touched" for everything, also for Windows.old with your old Documents in it.
    # Own = a ticked category can hold files of your own that are gone for good; the question then starts on No.
    param([string[]]$Keys)
    $say=@()
    if($Keys -contains 'PreviousWindows'){ $say+='Windows.old: it can hold your old Documents, pictures, desktop and browser data.' }
    if($Keys -contains 'DiskCheck'){ $say+='Disk check fragments: rescued pieces of your own files.' }
    if($Keys -contains 'DriverSetup'){ $say+='Driver installer folders such as C:\AMD and C:\NVIDIA: anything you saved there goes too.' }
    if($Keys -contains 'Recycle'){ $say+='Recycle Bin: everything in it.' }
    $own=($say.Count -gt 0)
    if(@($Keys | Where-Object { $_ -in 'UserTemp','WindowsTemp','StoreTemp' }).Count){ $say+='Temporary files: an installer or program you put in a Temp folder yourself goes too. Documents, pictures, videos, music and archives stay.' }
    # Only the browser entry can promise this, and not together with Windows.old: old browser profiles are in there.
    $t='Files in use are skipped.'
    if($Keys -contains 'Browser' -and $Keys -notcontains 'PreviousWindows'){ $t+=' Of your browsers only the saved copies of web pages go: cookies and saved passwords stay.' }
    if($say.Count){ $t+="`n`nDeleted for good, so look first if you are not sure:`n"+(($say | ForEach-Object { '  •  '+$_ }) -join "`n") }
    if($Keys -contains 'OldInstallers'){ $t+="`n`nOld installers go to the Recycle Bin"+$(if($Keys -contains 'Recycle'){', which is emptied as well.'}else{', so you can put them back.'}) }
    return [pscustomobject]@{Text=$t;Own=$own}
}

function Get-YumTopLevelFiles {
    # 5.27.7: the files directly in a category's folders (no sub-folders) that match its patterns and age.
    param($Category)
    $cut=(Get-Date).AddHours(-[double]$Category.MinAgeHours)
    foreach($r in @($Category.Roots)){
        if(-not $r -or -not [IO.Directory]::Exists([string]$r)){ continue }
        foreach($p in @($Category.Patterns)){
            foreach($fi in @((New-Object IO.DirectoryInfo ([string]$r)).GetFiles([string]$p))){
                if(($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($fi.Attributes -band [IO.FileAttributes]::System)){ continue }
                if($fi.LastWriteTime -le $cut -and $fi.CreationTime -le $cut -and $fi.Extension -ieq [IO.Path]::GetExtension([string]$p)){ $fi }   # *.exe also matches .exe_ in .NET: the extension must be exact
            }
        }
    }
}

function Measure-YumDiskJunk {
    # Read-only: how much each category holds right now (what a click would remove).
    # 5.27.3 (user: "loading bar on disk cleanup page"): -Progress (a synchronized hashtable) is told which category
    # is being measured and how many are done, for the page's progress strip.
    param([hashtable]$Progress)
    Initialize-YumDiskWalkType
    $admin=$false; try{ $admin=Test-YumIsElevated }catch{}
    $cats=@(Get-YumDiskJunkCategories)
    if($null -ne $Progress){ $Progress['Total']=$cats.Count; $Progress['Done']=0; $Progress['Found']=0.0 }
    foreach($c in $cats){
        if($null -ne $Progress){ $Progress.Current=[string]$c.Name }
        $bytes=0L;$files=0L
        # 5.18.0: every category is measured by YUMRAM's own walker (the Recycle Bin too - its folders on each drive).
        if($c.PSObject.Properties['TopOnly'] -and [bool]$c.TopOnly){ foreach($fi in @(Get-YumTopLevelFiles -Category $c)){ $bytes+=$fi.Length; $files++ } }
        else{ foreach($r in @($c.Roots)){ if(-not $r){continue}; $w=Invoke-YumCategoryWalk -Category $c -Root ([string]$r); $bytes+=$w.Bytes; $files+=$w.Files } }
        $locked=([bool]$c.Admin -and -not $admin)
        $special=if($c.PSObject.Properties['Special']){[string]$c.Special}else{''}
        $left=@($c.LeftAlone | Where-Object { $null -ne $_ }); $allLeft=($left.Count -gt 0 -and $files -eq 0)
        $windowsSizes=($special -and @($c.Roots).Count -eq 0 -and -not $allLeft)   # Windows works the size out itself while cleaning
        [pscustomobject]@{Key=$c.Key;Name=$c.Name;Advice=$c.Advice;Why=$c.Why;Effect=$c.Effect;Auto=[bool]$c.Auto;NeedsAdmin=[bool]$c.Admin;Locked=$locked;Bytes=$bytes;Files=$files;Special=$special;Roots=@($c.Roots | Where-Object { $_ -and [IO.Directory]::Exists([string]$_) });LeftAlone=$left;AllLeftAlone=$allLeft
            SizeText=$(if($windowsSizes){'Windows checks'}else{Format-YumBytes $bytes});Selected=($c.Advice -eq 'Clean' -and -not $locked -and $bytes -gt 0 -and -not $special)
            SubTitle=$(if($locked){'needs YUMRAM to run as administrator'}elseif($windowsSizes){'Windows'' own tool works out the size while cleaning (a few minutes)'}elseif($files -gt 0){('{0:N0} files{1}' -f $files,$(if($left.Count){', part left alone'}else{''}))}elseif($allLeft){'left alone: unusual place'}else{'nothing to clean'})}
        if($null -ne $Progress){ $Progress['Done']=[int]$Progress['Done']+1; $Progress['Found']=[double]$Progress['Found']+[double]$bytes }
    }
}

function Get-YumCatList {
    param($Category,[string]$Name)
    if($null -ne $Category.PSObject.Properties[$Name]){ return [string[]]@($Category.$Name) }
    return $null
}
function Invoke-YumCategoryWalk {
    # One folder of a category: measured, or cleaned with -Delete, by the same rules, so the size shown is what a click removes.
    # A category's Temp property says which of its folders are Temp folders: there only the types in $script:YumTempCleanTypes go.
    param($Category,[string]$Root,[switch]$Delete)
    Initialize-YumDiskWalkType
    $like=$(if($null -ne $Category.PSObject.Properties['Temp']){ [string]$Category.Temp }else{ '' })
    if($like -and $Root.TrimEnd('\') -like $like){ return [YumDiskWalk]::WalkEx($Root,[string[]]$script:YumTempCleanTypes,[double]$Category.MinAgeHours,[bool]$Delete,[string[]]$script:YumTempKeepExt,[string[]]$script:YumTempKeepDirs,$true) }
    # 5.29.3: in the folders that hold only crash dumps, only crash dumps go (DumpsOnly).
    $kinds=@($Category.Patterns); if($null -ne $Category.PSObject.Properties['DumpsOnly'] -and @($Category.DumpsOnly) -contains [IO.Path]::GetFileName($Root.TrimEnd('\'))){ $kinds=@('*.dmp','*.mdmp','*.hdmp') }
    return [YumDiskWalk]::WalkEx($Root,[string[]]$kinds,[double]$Category.MinAgeHours,[bool]$Delete,(Get-YumCatList $Category 'SkipExt'),(Get-YumCatList $Category 'SkipDirs'))
}
function Get-YumDiskCleanupLogPath {
    $dir=if($script:Yum -and $script:Yum.ConfigDirectory){[string]$script:Yum.ConfigDirectory}else{[string]$script:Yum.Root}
    return (Join-Path $dir 'disk-cleanup-last.txt')
}

function Get-YumSum {
    # Strict-mode safe total of one numeric property (Measure-Object has no .Sum on an empty list).
    param($Items,[string]$Property)
    $t=0.0; foreach($i in @($Items)){ if($null -ne $i){ try{ $t+=[double]$i.$Property }catch{} } }; return $t
}
function Format-YumBytes {
    param([double]$Bytes)
    if($Bytes -ge 1GB){ return ('{0:N1} GB' -f ($Bytes/1GB)) }
    if($Bytes -ge 1MB){ return ('{0:N0} MB' -f ($Bytes/1MB)) }
    if($Bytes -ge 1KB){ return ('{0:N0} KB' -f ($Bytes/1KB)) }
    return ('{0:N0} bytes' -f $Bytes)
}

function Get-YumDiskCleanOrder {
    # 5.28.6 (GitHub #37): the categories used to run in list order, so "Old installers" went to the Recycle Bin and
    # "Recycle Bin" (later in the list) then emptied it in the same clean - the installers were lost for good. The
    # Recycle Bin is now always emptied FIRST; categories that send files to it run after, so those files stay there.
    param($Categories)
    $list=@($Categories | Where-Object { $null -ne $_ })
    @($list | Where-Object { [string]$_.Key -eq 'Recycle' }) + @($list | Where-Object { [string]$_.Key -ne 'Recycle' })
}

function Invoke-YumDiskCleanup {
    # Cleans the given categories. Returns one row per category with what was freed and what was skipped.
    # -Progress (5.17.1): a synchronized hashtable the page reads while this runs: Done / Total categories, Current
    # name, Slow (a Windows tool that can take minutes), Freed so far, Finished.
    param([string[]]$Keys,[switch]$Automatic,[hashtable]$Progress)
    Initialize-YumDiskWalkType
    $admin=$false; try{ $admin=Test-YumIsElevated }catch{}
    $free0=0L; try{ $free0=[long](New-Object IO.DriveInfo ($env:SystemDrive)).AvailableFreeSpace }catch{}
    $all0=0L; $nDrives=0; try{ $all0=Get-YumLocalDrivesFree; $nDrives=@(Get-YumLocalDrives -Removable).Count }catch{}   # 5.28.8: every drive
    $deletedList=New-Object System.Collections.Generic.List[string]
    $cats=@(Get-YumDiskCleanOrder -Categories @(Get-YumDiskJunkCategories | Where-Object { $Keys -contains $_.Key }))
    if($null -ne $Progress){ $Progress.Total=$cats.Count; $Progress.Done=0; $Progress.Freed=0L; $Progress.Finished=$false }
    $out=foreach($c in $cats){
        if($null -ne $Progress){ $Progress.Current=[string]$c.Name; $Progress.Slow=[bool]($c.PSObject.Properties['Owned'] -and [bool]$c.Owned) }
        if([bool]$c.Admin -and -not $admin){ if($null -ne $Progress){ $Progress.Done=[int]$Progress.Done+1 }; [pscustomobject]@{Key=$c.Key;Name=$c.Name;Freed=0L;Deleted=0L;Skipped=0L;Note='needs administrator'}; continue }
        $freed=0L;$del=0L;$skip=0L;$note=''
        try{
            # 5.18.0 (owner: "I want the program to do it, not Windows"): no Windows tools any more - every category
            # (Recycle Bin and Delivery Optimization included) is cleaned by YUMRAM's own code.
            if($c.PSObject.Properties['Recycle'] -and [bool]$c.Recycle){
                Add-Type -AssemblyName Microsoft.VisualBasic
                Start-YumRecycleBatch   # 5.29.3 (Q-051): together they must fit, too
                foreach($fi in @(Get-YumTopLevelFiles -Category $c)){
                    # 5.28.5: a file too big for the Recycle Bin would be deleted for good: skipped, and said so.
                    if(-not (Get-YumRecycleBinRoom -Path $fi.FullName -Bytes $fi.Length).Fits){ $skip++; $note='some files did not fit in the Recycle Bin and were left alone'; continue }
                    try{ $len=$fi.Length; if(-not (Move-YumToRecycleBin -Path $fi.FullName -Bytes $len)){ $note='Windows could not keep some files in the Recycle Bin and removed them for good' }; $freed+=$len; $del++; [void]$deletedList.Add(('{0}	{1}	{2}' -f $c.Name,$fi.FullName,$len)) }catch{ $skip++ }
                }
            }
            elseif($c.PSObject.Properties['Owned'] -and [bool]$c.Owned){
                # Windows.old and upgrade leftovers: removed by YUMRAM, taking ownership where Windows locked them.
                Initialize-YumOwnedDeleteType
                foreach($r in @($c.Roots)){ if(-not $r -or -not [IO.Directory]::Exists([string]$r)){continue}; $w=[YumOwnedDelete]::Delete([string]$r,$true); $freed+=$w.Freed; $del+=$w.Deleted; $skip+=$w.Skipped; foreach($dp in $w.DeletedPaths){ [void]$deletedList.Add(('{0}	{1}' -f $c.Name,$dp)) } }
            }
            else { foreach($r in @($c.Roots)){ if(-not $r){continue}; $w=Invoke-YumCategoryWalk -Category $c -Root ([string]$r) -Delete; $freed+=$w.Freed; $del+=$w.Deleted; $skip+=$w.Skipped; foreach($dp in $w.DeletedPaths){ [void]$deletedList.Add(('{0}	{1}' -f $c.Name,$dp)) } } }
        }catch{ $note=$_.Exception.Message }
        if($null -ne $Progress){ $Progress.Done=[int]$Progress.Done+1; $Progress.Freed=[long]$Progress.Freed+$freed }
        [pscustomobject]@{Key=$c.Key;Name=$c.Name;Freed=$freed;Deleted=$del;Skipped=$skip;Note=$note;Left=$(if($null -ne $c.PSObject.Properties['LeftAlone']){ Get-YumLeftAloneNote -Items $c.LeftAlone }else{ '' })}
    }
    $out=@($out); $leftRows=@($out | Where-Object { $null -ne $_.PSObject.Properties['Left'] -and $_.Left })
    $total=[long](Get-YumSum $out 'Freed')
    # 5.15.3: an exact list of what was deleted (category, file, size) - Disk cleanup > "See what was deleted".
    try{
        $tab=[string][char]9
        $head=@(('YUMRAM disk cleanup {0}  -  freed {1}{2}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm'),(Format-YumBytes $total),$(if($Automatic){' (automatic weekly clean)'}else{''})),('Category'+$tab+'File'+$tab+'Bytes'),'')
        $tools=@($out | Where-Object { $_.Freed -gt 0 -and $_.Deleted -eq 0 } | ForEach-Object { [string]$_.Name+$tab+'done by Windows'' own tool'+$tab+[string]$_.Freed })
        [IO.File]::WriteAllLines((Get-YumDiskCleanupLogPath),[string[]]($head+$tools+@($deletedList)+@($leftRows | ForEach-Object { [string]$_.Name+$tab+[string]$_.Left })),(New-Object Text.UTF8Encoding($true)))
    }catch{}
    $free1=0L; try{ $free1=[long](New-Object IO.DriveInfo ($env:SystemDrive)).AvailableFreeSpace }catch{}
    $all1=0L; try{ $all1=Get-YumLocalDrivesFree }catch{}
    if($null -ne $Progress){ $Progress.Current=''; $Progress.Finished=$true }
    try{
        $script:Yum.Config['DiskCleanupLast']=(Get-Date).ToString('o')
        $script:Yum.Config['DiskCleanupFreedTotal']=[double]$script:Yum.Config['DiskCleanupFreedTotal']+$total
        [void](Save-YumConfig)
        Write-YumLog (('Disk cleanup{0}: freed {1} ({2}); Windows drive free {3} -> {4}.' -f $(if($Automatic){' (automatic)'}else{''}),(Format-YumBytes $total),(($out | Where-Object { $_.Freed -gt 0 } | ForEach-Object { '{0} {1}' -f $_.Name,(Format-YumBytes $_.Freed) }) -join ', '),(Format-YumBytes $free0),(Format-YumBytes $free1)) + $(if($nDrives -gt 1){ ' All {0} drives together: {1} -> {2} free.' -f $nDrives,(Format-YumBytes $all0),(Format-YumBytes $all1) }else{ '' }) + $(if($leftRows.Count){ ' '+(($leftRows | ForEach-Object { '{0}: {1}.' -f $_.Name,$_.Left }) -join ' ') }else{ '' }))
    }catch{}
    return [pscustomobject]@{Rows=$out;Freed=$total;DriveFreeBefore=$free0;DriveFreeAfter=$free1;AllFreeBefore=$all0;AllFreeAfter=$all1;Drives=$nDrives}
}

function Get-YumDiskUsage {
    # What's using a folder (WinDirStat-style): its biggest sub-folders and biggest files.
    # -Progress: a [YumDiskWalk+Progress] the window reads (counters) and sets Cancel on (Stop).
    param([string]$Path,[int]$TopFiles=40,$Progress=$null)
    Initialize-YumDiskWalkType
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $u=[YumDiskWalk]::Analyze($Path,$TopFiles,$Progress)
    $total=[math]::Max([double]1,[double]$u.Bytes)
    # 5.28.8 (QA): a folder Windows keeps private never reads as an empty folder (0 bytes, 0 files): it says so, sorts last
    # and cannot be opened from the window.
    $folders=@($u.Folders | Select-Object -First 60 | ForEach-Object { [pscustomobject]@{Name=$_.Name;Path=$_.Path;IsFolder=$_.IsFolder;Bytes=$_.Bytes;SizeText=$(if([bool]$_.Private){'Private'}else{Format-YumBytes $_.Bytes});Share=$(if([bool]$_.Private){0}else{[math]::Round(100*$_.Bytes/$total,1)});ShareText=$(if([bool]$_.Private){''}else{'{0:N0}%' -f (100*$_.Bytes/$total)});Files=$_.Files;FilesText=$(if([bool]$_.Private){'not opened'}elseif([long]$_.Files -eq 1){'1 file'}else{'{0:N0} files' -f $_.Files});Private=[bool]$_.Private;Denied=[long]$_.Denied;Display=$(if([bool]$_.Private){$_.Name+'  (Windows keeps it private)'}elseif([long]$_.Denied -gt 0){'{0}  (+{1:N0} private)' -f $_.Name,[long]$_.Denied}else{$_.Name})} })
    $files=@($u.TopFiles | ForEach-Object { [pscustomobject]@{Name=$_.Name;Path=$_.Path;Folder=[IO.Path]::GetDirectoryName($_.Path);Bytes=$_.Bytes;SizeText=(Format-YumBytes $_.Bytes);Modified=$_.Modified.ToString('yyyy-MM-dd')} })
    [pscustomobject]@{Path=$Path;Folders=$folders;TopFiles=$files;Bytes=$u.Bytes;Files=$u.Files;Denied=$u.Denied;Cancelled=[bool]$u.Cancelled;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1)}
}

function Test-YumDiskAutoCleanDue {
    try{
        if(-not [bool]$script:Yum.Config['DiskAutoClean']){return $false}
        $last=[string]$script:Yum.Config['DiskCleanupLast']
        if([string]::IsNullOrWhiteSpace($last)){return $true}
        return (((Get-Date)-[datetime]$last).TotalDays -ge 7)
    }catch{ return $false }
}
