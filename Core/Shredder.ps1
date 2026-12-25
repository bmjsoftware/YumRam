#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
Set-StrictMode -Version Latest
# 5.27.8: file shredder (competitors: Eraser, CCleaner Drive Wiper, Glary File Shredder, BleachBit). Deletes files so
# recovery tools such as Recuva cannot bring them back: the content is overwritten with random data once (NIST SP
# 800-88: one overwrite is enough on modern drives; 35-pass "Gutmann" runs only waste time), written through to the
# disk, then the file is cut to zero length, renamed to a random name (so the old name is gone from the folder index
# too) and deleted. Nothing goes to the Recycle Bin.
# Honest limits, said in the result: an SSD may keep old copies in its spare area (whole-drive encryption is the real
# answer there), and OneDrive keeps deleted files online for 30 days.
# Never touches Windows, Program Files, ProgramData, YUMRAM itself, a whole drive, or the main user folders themselves.

function Get-YumShredRefusal {
    # '' when the path may be shredded, otherwise the reason in plain words. Pure path logic plus attributes (tested).
    param([string]$Path)
    if([string]::IsNullOrWhiteSpace($Path)){ return 'no path' }
    try{ $full=[IO.Path]::GetFullPath($Path.Trim().Trim('"')) }catch{ return 'not a valid path' }
    if($full.StartsWith('\\')){ return 'it is on a network drive (the server may keep copies)' }
    $t=$full.TrimEnd('\')
    if($t.Length -le 2){ return 'it is a whole drive' }
    $no=@($env:windir,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:ProgramW6432,$env:ProgramData,[string]$script:Yum['Root'],$(try{Get-YumInstallRoot}catch{''}))
    foreach($n in $no){
        if(-not $n){ continue }; $n=$n.TrimEnd('\')
        if($t -ieq $n -or $t.StartsWith($n+'\',[StringComparison]::OrdinalIgnoreCase)){ return ('it is inside {0}, which Windows or your programs need' -f $n) }
    }
    $leaf=[IO.Path]::GetFileName($t); $parent=[IO.Path]::GetDirectoryName($t)
    if($parent -and $parent.TrimEnd('\').Length -le 2 -and ($leaf.StartsWith('$') -or $leaf -in 'System Volume Information','Recovery','Boot','EFI','Users','pagefile.sys','hiberfil.sys','swapfile.sys')){ return 'Windows needs it' }
    $keep=@($env:USERPROFILE)
    foreach($f in 'Desktop','MyDocuments','MyPictures','MyMusic','MyVideos'){ try{ $keep+=[Environment]::GetFolderPath($f) }catch{} }
    if($env:USERPROFILE){ foreach($f in 'Downloads','AppData','OneDrive'){ $keep+=(Join-Path $env:USERPROFILE $f) } }
    if($env:OneDrive){ $keep+=$env:OneDrive }
    foreach($k in $keep){ if($k -and $t -ieq $k.TrimEnd('\')){ return 'it is one of your main folders - shred the files inside it instead' } }
    try{
        $item=Get-Item -LiteralPath $full -Force -ErrorAction Stop
        if($item.Attributes -band [IO.FileAttributes]::System){ return 'it is a Windows system file' }
    }catch{ return 'it was not found' }
    return ''
}

function Get-YumShredDriveKind {
    # 'SSD', 'HDD' or '' for the drive holding Path (Storage module; cached per drive letter).
    param([string]$Path)
    try{
        $letter=([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))).Substring(0,1).ToUpperInvariant()
        if($null -eq $script:Yum['ShredDriveKind']){ $script:Yum['ShredDriveKind']=@{} }
        $cache=$script:Yum['ShredDriveKind']; if($cache.ContainsKey($letter)){ return $cache[$letter] }
        $kind=''
        $part=Get-Partition -DriveLetter $letter -ErrorAction Stop | Select-Object -First 1
        $pd=Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.DeviceId -eq [string]$part.DiskNumber } | Select-Object -First 1
        if($pd){ $m=[string]$pd.MediaType; if($m -eq 'SSD' -or [string]$pd.BusType -eq 'NVMe'){ $kind='SSD' } elseif($m -eq 'HDD'){ $kind='HDD' } }
        $cache[$letter]=$kind; return $kind
    }catch{ return '' }
}

function Get-YumShredReparseTag {
    # 5.28.6 (GitHub #37): the reparse tag of a file or folder (0 when it has none or it cannot be read). Read with
    # FindFirstFile, which never opens the item - so a cloud file is not downloaded just to look at it.
    param([string]$Path)
    if(-not ('YumShredReparse' -as [type])){
        $src=@'
using System; using System.Runtime.InteropServices;
public static class YumShredReparse {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData { public uint Attributes; public uint C1, C2, A1, A2, W1, W2; public uint SizeHigh, SizeLow, Reserved0, Reserved1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr FindFirstFileW(string name, out FindData data);
    [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr handle);
    public static uint Tag(string path) {
        FindData d; IntPtr h = FindFirstFileW(path.TrimEnd('\\'), out d);
        if (h == new IntPtr(-1)) return 0;
        FindClose(h);
        return (d.Attributes & 0x400) != 0 ? d.Reserved0 : 0;
    }
}
'@
        if(Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue){ Add-YumCompiledType -TypeName 'YumShredReparse' -Source $src } else { Add-Type -TypeDefinition $src }
    }
    try{ return [uint32][YumShredReparse]::Tag($Path) }catch{ return [uint32]0 }
}

function Get-YumShredItemKind {
    # 5.28.6 (GitHub #37): every OneDrive file carries the ReparsePoint attribute, so "ReparsePoint = link" only deleted
    # OneDrive files (no overwrite) while saying they can't be recovered. Pure logic (tested):
    #   'link'      - a symbolic link (tag 0xA000000C) or junction / mount point (0xA0000003), or a reparse point whose
    #                 tag cannot be read: removed as a link, never followed or overwritten.
    #   'cloudonly' - a cloud file whose data is not on this PC (online-only: Offline, RecallOnOpen or
    #                 RecallOnDataAccess): only deleted - opening it would download it first - and the result says so.
    #   'file'      - everything else, including OneDrive files that are on this PC: overwritten, then deleted.
    param([int64]$Attributes,[uint32]$Tag)
    if(($Attributes -band 0x400) -ne 0){
        if($Tag -eq [uint32]2684354572 -or $Tag -eq [uint32]2684354563 -or $Tag -eq [uint32]0){ return 'link' }   # 0xA000000C, 0xA0000003
    }
    if(($Attributes -band (0x1000 -bor 0x40000 -bor 0x400000)) -ne 0){ return 'cloudonly' }
    return 'file'
}

function Get-YumShredNames {
    # 5.29.3 (Q-052): a file can have a second name on the same drive (a hard link): one file, two places. Overwriting it
    # through one name destroyed it under the other one too. Returns @{Count;Others;Id}: how many names the file has (0 = Windows
    # did not say), the other names, and the file's number on its drive (the same under every name). Others can be empty although
    # Count is above 1, when Windows cannot list them.
    param([string]$Path)
    $others=@(); $count=0; $id=''
    try{
        if(-not ('YumShredNames' -as [type])){
            $src=@'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text; using Microsoft.Win32.SafeHandles;
public static class YumShredNames {
    [StructLayout(LayoutKind.Sequential)] struct Info { public uint Attr, Created1, Created2, Accessed1, Accessed2, Written1, Written2, Serial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info info);
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern IntPtr FindFirstFileNameW(string name, uint flags, ref uint length, StringBuilder link);
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool FindNextFileNameW(IntPtr find, ref uint length, StringBuilder link);
    [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr find);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern uint GetLongPathNameW(string path, StringBuilder full, uint size);
    // "C:\Users\RUNNER~1" and "C:\Users\runneradmin" are the same folder; Names gives the long form.
    public static string Long(string path) { StringBuilder b = new StringBuilder(32768); uint n = GetLongPathNameW(path, b, 32768); return n == 0 || n >= 32768 ? path : b.ToString(); }
    // "names|drive-number", or "" when Windows does not say.
    public static string Look(string path) {
        using (SafeFileHandle h = CreateFileW(path, 0x80, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero)) {
            Info i; return (h.IsInvalid || !GetFileInformationByHandle(h, out i)) ? "" : i.Links + "|" + i.Serial.ToString("x8") + "-" + i.IndexHigh.ToString("x8") + i.IndexLow.ToString("x8");
        }
    }
    // Every name of the file, each from the root of its drive ("\folder\name").
    public static string[] Names(string path) {
        List<string> all = new List<string>(); StringBuilder b = new StringBuilder(32768); uint n = 32768;
        IntPtr f = FindFirstFileNameW(path, 0, ref n, b); if (f == new IntPtr(-1)) return all.ToArray();
        try { do { all.Add(b.ToString()); n = 32768; } while (all.Count < 1024 && FindNextFileNameW(f, ref n, b)); } finally { FindClose(f); }
        return all.ToArray();
    }
}
'@
            if(Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue){ Add-YumCompiledType -TypeName 'YumShredNames' -Source $src } else { Add-Type -TypeDefinition $src }
        }
        $full=[YumShredNames]::Long([IO.Path]::GetFullPath($Path)); $look=[YumShredNames]::Look($full)
        if($look){ $count=[int]$look.Split('|')[0]; $id=$look.Split('|')[1] }
        if($count -gt 1){
            $drive=[IO.Path]::GetPathRoot($full).TrimEnd('\'); $all=@([YumShredNames]::Names($full) | ForEach-Object { $drive+$_ })
            # Only when the file's own name is in the list do these paths fit the drive letter (not so for a mapped folder).
            if(@($all | Where-Object { $_ -ieq $full }).Count){ $others=@($all | Where-Object { $_ -ine $full }) }
        }
    }catch{}
    return [pscustomobject]@{Count=[int]$count;Others=[string[]]$others;Id=$id}
}

function Get-YumShredCount {
    # What the question before shredding says: how many files and bytes, how many are online only, how many stay under another
    # name that was not picked (Kept, KeptAt = one such place), and how many are left alone because Windows does not say (Unknown),
    # and how many folders could not be opened (Closed, ClosedAt = one of them).
    # Runs in the background: tens of thousands of files take a while (UI\DiskCleanupPage.ps1).
    param([string[]]$Paths)
    $set=Get-YumShredFiles -Paths $Paths; $all=@($set.Files); $closed=@($set.Closed); $picked=New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase); foreach($f in $all){ [void]$picked.Add($f) }
    $bytes=0L; $cloud=0; $unknown=0; $packed=0; $ssd=$false; $more=@{}; $links=0   # 5.29.3 (line 241): links are counted, so the question can name them
    foreach($f in $all){
        if($f.StartsWith('link:')){ $links++; continue }
        try{
            $fi=New-Object IO.FileInfo($f); $a=[int]$fi.Attributes; $kind=Get-YumShredItemKind -Attributes $a -Tag $(if($a -band 0x400){Get-YumShredReparseTag -Path $f}else{[uint32]0})
            if($kind -eq 'link'){ $links++; continue }
            $bytes+=$fi.Length
            if($kind -eq 'cloudonly'){ $cloud++; continue }
            if($a -band 0x800){ $packed++; if((Get-YumShredDriveKind -Path $f) -eq 'SSD'){ $ssd=$true } }
            $n=Get-YumShredNames -Path $f
            if($n.Count -lt 1){ $unknown++ }
            elseif($n.Count -gt 1){ if(-not $more.ContainsKey($n.Id)){ $more[$n.Id]=@{Names=$n.Count;Picked=0;At=[string](@($n.Others | Where-Object { -not $picked.Contains($_) }) | Select-Object -First 1)} }; $more[$n.Id].Picked++ }
        }catch{ $unknown++ }
    }
    $kept=0; $at=''; foreach($m in $more.Values){ if($m.Picked -lt $m.Names){ $kept+=$m.Picked; if(-not $at){ $at=$m.At } } }
    return [pscustomobject]@{Files=$all.Count;Bytes=$bytes;CloudOnly=$cloud;Kept=$kept;KeptAt=[string]$at;Unknown=$unknown;Closed=$closed.Count;ClosedAt=[string]($closed | Select-Object -First 1);Packed=$packed;Ssd=$ssd;Links=$links}
}

function Get-YumShredLinksText {
    # 5.29.3 (line 241): a link among the picked items is only removed - what it leads to stays, so nothing about it is
    # called shredded. Before (the question) and after (-Done). Tested.
    param([int]$Count,[switch]$Done)
    if($Done){ if($Count -eq 1){ return 'Links removed: 1. The file or folder it leads to is still there.' }; return ('Links removed: {0}. The files or folders they lead to are still there.' -f $Count) }
    if($Count -eq 1){ return '1 of them is a link. YUMRAM removes only the link; the file or folder it leads to stays.' }
    return ('{0} of them are links. YUMRAM removes only the link; the file or folder it leads to stays.' -f $Count)
}

function Get-YumShredPackedText {
    # 5.29.3: files that Windows keeps compressed. Overwriting one makes Windows write to another place on the drive, so the old
    # content stays in the free space (measured: all of it). Said before and after shredding.
    param([int]$Count,[bool]$Ssd=$false,[switch]$Done)
    $it=$(if($Count -eq 1){'it'}else{'them'})
    $a=$(if($Done){ 'NOT overwritten: {0} file{1} that Windows keeps compressed. The old content is still in the drive''s free space, where a recovery program may find it.' -f $Count,$(if($Count -eq 1){''}else{'s'}) }
         else{ '{0} of them {1} compressed by Windows. YUMRAM can delete {2} but not overwrite {2}: the old content stays in the drive''s free space, where a recovery program may find it.' -f $Count,$(if($Count -eq 1){'is'}else{'are'}),$it })
    return ($a+$(if($Ssd){' An SSD usually clears that space by itself after a while.'}else{' "Wipe free space" on the Disk cleanup page overwrites it.'}))
}

function Remove-YumShredFile {
    # Overwrite once with random data (through to the disk, up to the end of the last 4 KB cluster), cut to zero,
    # rename to a random name, delete. Returns @{Ok;Bytes;Message;CloudOnly}, OtherNames when only this name was removed, and
    # Packed when Windows kept the file compressed (Get-YumShredPackedText).
    param([string]$Path)
    $len=0L
    try{
        $fi=New-Object IO.FileInfo($Path)
        $tag=[uint32]0; if(($fi.Attributes -band [IO.FileAttributes]::ReparsePoint)){ $tag=Get-YumShredReparseTag -Path $Path }
        $kind=Get-YumShredItemKind -Attributes ([int64][int]$fi.Attributes) -Tag $tag
        if($kind -eq 'link'){ $fi.Delete(); return [pscustomobject]@{Ok=$true;Bytes=0L;Message='link removed (its target was not touched)';CloudOnly=$false;Link=$true} }
        # 5.28.6 (GitHub #37): an online-only cloud file has nothing on this PC to overwrite: deleted, and said so.
        if($kind -eq 'cloudonly'){ if($fi.IsReadOnly){ $fi.IsReadOnly=$false }; $fi.Delete(); return [pscustomobject]@{Ok=$true;Bytes=0L;Message='online-only file: deleted, not overwritten';CloudOnly=$true} }
        # 5.29.3 (Q-052): the same file under another name: only this name goes, the file stays whole under the other one.
        $names=Get-YumShredNames -Path $Path
        if($names.Count -lt 1){ return [pscustomobject]@{Ok=$false;Bytes=0L;Message='left as it is, because Windows does not say whether the same file also has another name';CloudOnly=$false} }
        if($names.Count -gt 1){
            $locked=$fi.IsReadOnly
            try{ if($locked){ $fi.IsReadOnly=$false }; [IO.File]::Delete($Path) }
            finally{ if($locked){ foreach($n in @($Path)+@($names.Others)){ if([IO.File]::Exists($n)){ try{ (New-Object IO.FileInfo($n)).IsReadOnly=$true }catch{}; break } } } }   # all names share it
            return [pscustomobject]@{Ok=$true;Bytes=0L;Message='only this name removed: the same file has another name';CloudOnly=$false;OtherNames=[string[]]@($names.Others);FileId=$names.Id}
        }
        if($fi.IsReadOnly){ $fi.IsReadOnly=$false }
        $len=$fi.Length; $packed=[bool]([int]$fi.Attributes -band 0x800)
        $rng=New-Object Security.Cryptography.RNGCryptoServiceProvider
        $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::None,1048576,[IO.FileOptions]::WriteThrough)
        try{
            $buf=New-Object byte[] 1048576; $rng.GetBytes($buf)
            $total=[long]([math]::Ceiling($len/4096.0)*4096); $done=0L; $since=0L
            # 5.29.3: first exactly the file itself, then the rest of its last cluster. Windows keeps a very small file inside its
            # own list of files; written longer at once, it moved out, and the old text stayed behind in that list.
            foreach($end in $len,$total){
                while($done -lt $end){
                    $n=[int][math]::Min($buf.Length,$end-$done)
                    $fs.Write($buf,0,$n); $done+=$n; $since+=$n
                    if($since -ge 64MB){ $rng.GetBytes($buf); $since=0L }
                }
                $fs.Flush($true)
            }
            $fs.SetLength(0); $fs.Flush($true)
        } finally { $fs.Dispose(); $rng.Dispose() }
        $dir=[IO.Path]::GetDirectoryName($Path)
        $tmp=Join-Path $dir ([guid]::NewGuid().ToString('N').Substring(0,12)+'.tmp')
        [IO.File]::Move($Path,$tmp)
        try{ $old=[datetime]'2000-01-01'; [IO.File]::SetCreationTime($tmp,$old); [IO.File]::SetLastWriteTime($tmp,$old); [IO.File]::SetLastAccessTime($tmp,$old) }catch{}
        [IO.File]::Delete($tmp)
        return [pscustomobject]@{Ok=$true;Bytes=$len;Message='';CloudOnly=$false;FileId=$names.Id;Packed=$packed}
    }catch [IO.IOException]{
        return [pscustomobject]@{Ok=$false;Bytes=0L;Message='it is open in another program - close it and try again';CloudOnly=$false}
    }catch [UnauthorizedAccessException]{
        return [pscustomobject]@{Ok=$false;Bytes=0L;Message='Windows would not allow it (no permission)';CloudOnly=$false}
    }catch{
        return [pscustomobject]@{Ok=$false;Bytes=0L;Message=$_.Exception.Message;CloudOnly=$false}
    }
}

function Test-YumShredFolderLink {
    # A folder that is a symbolic link or junction (or a reparse point whose tag cannot be read): never walked.
    param([IO.DirectoryInfo]$Folder)
    if(-not ($Folder.Attributes -band [IO.FileAttributes]::ReparsePoint)){ return $false }
    return ((Get-YumShredItemKind -Attributes ([int64][int]$Folder.Attributes) -Tag (Get-YumShredReparseTag -Path $Folder.FullName)) -eq 'link')
}

function Get-YumShredFiles {
    # Every file under the given paths (folders recursively; links are removed, never followed). Refused paths are
    # returned separately with their reason. Closed (5.29.3, Q-060): folders Windows did not let YUMRAM look into (or that are
    # gone) - what is in them is not shredded, and the question and the result say so.
    param([string[]]$Paths)
    $files=New-Object Collections.Generic.List[string]; $dirs=New-Object Collections.Generic.List[string]; $refused=New-Object Collections.Generic.List[object]; $closed=New-Object Collections.Generic.List[string]
    foreach($p in @($Paths | Where-Object { $_ })){
        $why=Get-YumShredRefusal -Path $p
        if($why){ $refused.Add([pscustomobject]@{Path=$p;Reason=$why}); continue }
        $full=[IO.Path]::GetFullPath($p.Trim().Trim('"'))
        if([IO.File]::Exists($full)){ $files.Add($full); continue }
        # The picked folder itself may be a link (a junction to a game moved to another drive): only the link is
        # removed. Walking it would shred the real folder behind it.
        # 5.28.6 (GitHub #37): only a real link counts - OneDrive folders carry the ReparsePoint attribute too.
        $top=New-Object IO.DirectoryInfo($full)
        if($top.Exists -and (Test-YumShredFolderLink -Folder $top)){ $files.Add('link:'+$full); continue }
        $dirs.Add($full)
        $stack=New-Object Collections.Generic.Stack[string]; $stack.Push($full)
        while($stack.Count){
            $d=$stack.Pop(); $inside=@(); $all=$true
            try{ foreach($f in [IO.Directory]::GetFiles($d)){ $files.Add($f) } }catch{ $all=$false }
            try{ $inside=@([IO.Directory]::GetDirectories($d)) }catch{ $all=$false }
            if(-not $all){ $closed.Add($d) }
            foreach($s in $inside){
                try{
                    if(Test-YumShredFolderLink -Folder (New-Object IO.DirectoryInfo($s))){ $files.Add('link:'+$s); continue }
                    $dirs.Add($s); $stack.Push($s)
                }catch{ $closed.Add($s) }
            }
        }
    }
    return [pscustomobject]@{Files=$files.ToArray();Folders=$dirs.ToArray();Refused=$refused.ToArray();Closed=$closed.ToArray()}
}

function Get-YumShredClosedText {
    # What is said about folders YUMRAM could not look into, before asking and (-Done) in the result (5.29.3, Q-060).
    param([int]$Count,[string]$Where='',[switch]$Done)
    $what=$(if($Count -eq 1){'1 folder'}else{'{0} folders' -f $Count}); $at=$(if($Where){', for example {0}' -f $Where}else{''})
    if($Done){ return ('NOT everything was shredded: YUMRAM could not open {0}{1}. What is in {2} is still there.' -f $what,$at,$(if($Count -eq 1){'it'}else{'them'})) }
    return ('YUMRAM cannot open {0}{1}. What is in {2} will NOT be shredded.' -f $what,$at,$(if($Count -eq 1){'it'}else{'them'}))
}

function Get-YumShredKeptText {
    # What is said about files that also have another name, before asking and (-Done) in the result.
    param([int]$Count,[string]$Where='',[switch]$Done)
    $at=$(if($Where){', for example {0}' -f $Where}else{''})
    if($Done){
        if($Count -eq 1){ return ('Not shredded: 1 file that also has another name on this drive{0}. Only the name you picked was removed; the file is still there under the other one. To destroy it, shred it there too.' -f $at) }
        return ('Not shredded: {0} files that also have another name on this drive{1}. Only the names you picked were removed; the files are still there under the other ones. To destroy them, shred them there too.' -f $Count,$at)
    }
    if($Count -eq 1){ return ('1 of them also has another name on this drive{0}. It is the same file, so YUMRAM removes only the name you picked and leaves the file whole. To destroy it, shred it there too.' -f $at) }
    return ('{0} of them also have another name on this drive{1}. They are the same files, so YUMRAM removes only the names you picked and leaves those files whole. To destroy them, shred them there too.' -f $Count,$at)
}

function Invoke-YumShred {
    # Shreds files and folders. Returns @{Shredded;Packed;Kept;Closed;Failed;Bytes;Refused;Problems;Ssd;OneDrive;Message}.
    param([string[]]$Paths)
    $set=Get-YumShredFiles -Paths $Paths
    $ok=0; $bytes=0L; $problems=New-Object Collections.Generic.List[string]; $ssd=$false; $od=$false; $cloud=0; $packed=0; $packedBytes=0L; $links=0
    $half=New-Object Collections.Generic.List[object]; $gone=@{}   # names removed only; files really overwritten, by their number
    foreach($f in $set.Files){
        if($f.StartsWith('link:')){ try{ [IO.Directory]::Delete($f.Substring(5),$false); $links++ }catch{ $problems.Add(('{0}: {1}' -f $f.Substring(5),$_.Exception.Message)) }; continue }
        if((Get-YumShredDriveKind -Path $f) -eq 'SSD'){ $ssd=$true }
        if($env:OneDrive -and $f.StartsWith($env:OneDrive.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ $od=$true }
        $r=Remove-YumShredFile -Path $f
        # 5.28.6 (GitHub #37): online-only cloud files are only deleted - counted apart, never called "shredded".
        if($r.Ok -and $r.PSObject.Properties['CloudOnly'] -and [bool]$r.CloudOnly){ $cloud++; $od=$true }
        elseif($r.Ok -and $r.PSObject.Properties['Link'] -and [bool]$r.Link){ $links++ }   # 5.29.3 (line 241): a removed link is not a shredded file
        elseif($r.Ok -and $r.PSObject.Properties['OtherNames']){ $half.Add($r) }
        elseif($r.Ok){ $ok++; $bytes+=[long]$r.Bytes; if($r.PSObject.Properties['FileId'] -and $r.FileId){ $gone[[string]$r.FileId]=$true }; if($r.PSObject.Properties['Packed'] -and [bool]$r.Packed){ $packed++; $bytes-=[long]$r.Bytes; $packedBytes+=[long]$r.Bytes } } else { $problems.Add(('{0}: {1}' -f [IO.Path]::GetFileName($f),$r.Message)) }
    }
    # 5.29.3 (Q-052): every name was picked: under the last one the file was overwritten, so it is gone and counts as shredded.
    $kept=0; $where=''
    foreach($h in $half){
        if($gone.ContainsKey([string]$h.FileId)){ $ok++; continue }
        $kept++; if(-not $where){ $where=[string](@($h.OtherNames | Where-Object { [IO.File]::Exists($_) }) | Select-Object -First 1) }
    }
    # Folders: deepest first, only once empty (a file that could not be shredded keeps its folder).
    foreach($d in @($set.Folders | Sort-Object { $_.Length } -Descending)){
        try{ if(-not @([IO.Directory]::EnumerateFileSystemEntries($d)).Count){ $tmp=Join-Path ([IO.Path]::GetDirectoryName($d)) ([guid]::NewGuid().ToString('N').Substring(0,12)); [IO.Directory]::Move($d,$tmp); [IO.Directory]::Delete($tmp,$false) } }catch{}
    }
    $closed=@($set.Closed)
    $msg=if($ok -gt $packed){ 'Shredded {0} file{1} ({2:N1} MB). Recovery programs can''t bring {3} back.' -f ($ok-$packed),$(if($ok-$packed -eq 1){''}else{'s'}),($bytes/1MB),$(if($ok-$packed -eq 1){'it'}else{'them'}) }elseif($packed){ '' }elseif($cloud -eq 0 -and $kept -eq 0){ 'Nothing was shredded.' }else{ '' }
    if($links){ $msg=($msg+' '+(Get-YumShredLinksText -Count $links -Done)).Trim() }
    if($packed){ $msg=((Get-YumShredPackedText -Count $packed -Ssd $ssd -Done)+' '+$msg).Trim() }
    if($closed.Count){ $msg=((Get-YumShredClosedText -Count $closed.Count -Where ([string]$closed[0]) -Done)+' '+$msg).Trim() }   # first: it matters most
    if($cloud){ $msg=($msg+(' Only deleted, not shredded: {0} file{1} stored online only (in OneDrive or another cloud), so there was nothing on this PC to overwrite. A copy stays in the cloud''s online recycle bin - empty it there too.' -f $cloud,$(if($cloud -eq 1){''}else{'s'}))).Trim() }
    if($kept){ $msg=($msg+' '+(Get-YumShredKeptText -Count $kept -Where $where -Done)).Trim() }
    if($problems.Count){ $msg+=(' {0} could not be shredded: {1}' -f $problems.Count,((@($problems) | Select-Object -First 3) -join '; ')) }
    foreach($x in $set.Refused){ $msg+=(' Not shredded: {0} - {1}.' -f $x.Path,$x.Reason) }
    if($ssd){ $msg+=' Note: this is an SSD. SSDs move data around inside themselves, so a lab could still find old pieces in the drive''s spare area; turning on BitLocker or device encryption is what fully protects an SSD.' }
    if($od -and -not $cloud){ $msg+=' Note: OneDrive keeps deleted files in its online recycle bin for 30 days - empty it at onedrive.live.com too.' }
    try{ Write-YumLog ('Shredder: {0} file(s), {1:N0} bytes, {2} online-only deleted, {5} kept under another name, {3} problem(s), {4} refused, {6} folder(s) could not be opened, {7} compressed by Windows.' -f $ok,($bytes+$packedBytes),$cloud,$problems.Count,@($set.Refused).Count,$kept,$closed.Count,$packed) }catch{}
    return [pscustomobject]@{Shredded=$ok;Packed=$packed;CloudOnly=$cloud;Kept=$kept;Closed=$closed.Count;Failed=$problems.Count;Bytes=($bytes+$packedBytes);Refused=@($set.Refused);Problems=$problems.ToArray();Ssd=$ssd;OneDrive=$od;Links=$links;Message=$msg}
}

# Right-click "Shred with YUMRAM" (files and folders, per user, no administrator). YUMRAM.exe --shred hands the paths
# to the running YUMRAM through shred-request.txt, and YUMRAM always asks before shredding.
$script:YumShredMenuKeys=@('Software\Classes\*\shell\YUMRAMShred','Software\Classes\Directory\shell\YUMRAMShred')
function Test-YumShredMenu { try{ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:YumShredMenuKeys[0]+'\command'); if($k){ $k.Close(); return $true } }catch{}; return $false }
function Set-YumShredMenu {
    param([bool]$On)
    $exe=Join-Path (Get-YumInstallRoot) 'YUMRAM.exe'
    if($On -and -not [IO.File]::Exists($exe)){ throw 'YUMRAM.exe is missing next to YUMRAM - the menu entry needs it.' }
    foreach($p in $script:YumShredMenuKeys){
        try{ [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($p,$false) }catch{}
        if(-not $On){ continue }
        $k=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($p)
        try{ $k.SetValue('MUIVerb','Shred with YUMRAM'); $k.SetValue('Icon',('"{0}",0' -f $exe)) } finally { $k.Close() }
        $c=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($p+'\command')
        try{ $c.SetValue('',('"{0}" --shred "%1"' -f $exe)) } finally { $c.Close() }
    }
    try{ Write-YumLog ('Right-click "Shred with YUMRAM": {0}.' -f $(if($On){'added'}else{'removed'})) }catch{}
}

# 5.28.4: wipe free space (CCleaner Drive Wiper, BleachBit, Eraser, Glary Tracks Eraser). Files deleted the normal way
# stay readable on a hard drive until something overwrites them; this overwrites all free space with Windows' own tool
# (cipher /w: zeros, ones, then random data), so recovery tools such as Recuva find nothing. Files are not touched.
# Hard drives only: on an SSD Windows already erases deleted data (TRIM) and filling the drive only wears it.
$script:YumWipeFolderName='EFSTMPWP'   # the folder cipher /w fills at the drive's root while it runs
function Get-YumFreeSpaceWipeRefusal {
    # '' when the free space of a drive of this kind and format can be wiped; otherwise the reason, in plain words.
    param([string]$Kind,[string]$Format,[string]$Type='Fixed')
    if($Type -notin 'Fixed','Removable'){ return 'not a drive in or plugged into this PC' }
    if($Kind -eq 'SSD'){ return 'an SSD - Windows already erases deleted files there (TRIM), and filling it would only wear the drive' }
    # 5.28.5: USB sticks and memory cards (Windows calls them Removable; their kind is unknown) are flash memory, and
    # three passes over them only wear them out. External USB hard drives show as Fixed and stay allowed.
    if($Kind -ne 'HDD' -and $Type -eq 'Removable'){ return 'a USB stick or memory card - flash memory, where wiping only wears it out' }
    if($Format -ne 'NTFS'){ return ('formatted {0} - Windows'' wipe tool works on NTFS drives' -f $(if($Format){$Format}else{'in an unknown way'})) }
    return ''
}
function Get-YumFreeSpaceWipeDrives {
    # Every drive in the PC with its free space, kind (HDD/SSD) and the reason it cannot be wiped ('' = it can).
    $rows=@()
    foreach($d in [IO.DriveInfo]::GetDrives()){
        $type=''; $fmt=''; $free=0L; $label=''
        try{ $type=[string]$d.DriveType; if($type -notin 'Fixed','Removable' -or -not $d.IsReady){ continue }; $fmt=[string]$d.DriveFormat; $free=[int64]$d.AvailableFreeSpace; $label=[string]$d.VolumeLabel }catch{ continue }
        if($type -notin 'Fixed','Removable'){ continue }
        $kind=Get-YumShredDriveKind -Path $d.Name
        $rows+=[pscustomobject]@{Letter=$d.Name.Substring(0,1).ToUpperInvariant();Root=$d.Name;Free=$free;Kind=$kind;Format=$fmt;Label=$label;Refusal=(Get-YumFreeSpaceWipeRefusal -Kind $kind -Format $fmt -Type $type)}
    }
    return @($rows)
}
function Get-YumFreeSpaceWipeEstimate {
    # Three passes over the free space at about 100 MB/s (a typical hard drive), at least a minute.
    param([int64]$FreeBytes)
    return [TimeSpan]::FromSeconds([Math]::Max(60,[Math]::Ceiling(3*[double]$FreeBytes/100MB)))
}
function Format-YumDuration {
    param([TimeSpan]$Span)
    if($Span.TotalMinutes -lt 60){ return ('{0} min' -f [Math]::Max(1,[int][Math]::Round($Span.TotalMinutes))) }
    $h=[int][Math]::Floor($Span.TotalHours); $m=[int]$Span.Minutes
    return $(if($m){ '{0} h {1} min' -f $h,$m }else{ '{0} h' -f $h })
}
function Start-YumFreeSpaceWipe {
    # Starts cipher /w on one drive (no window) and returns its process. Leftovers of an earlier stopped wipe go first.
    param([Parameter(Mandatory=$true)][string]$Letter)
    if($Letter -notmatch '^[A-Za-z]$'){ throw 'Not a drive letter.' }
    Remove-YumFreeSpaceWipeLeftover -Letter $Letter | Out-Null
    $psi=New-Object Diagnostics.ProcessStartInfo((Join-Path ([Environment]::SystemDirectory) 'cipher.exe'),('/w:{0}:\' -f $Letter.ToUpperInvariant()))
    $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true; $psi.WorkingDirectory=[Environment]::SystemDirectory
    return [Diagnostics.Process]::Start($psi)
}
function Remove-YumFreeSpaceWipeLeftover {
    # A wipe that was stopped leaves its fill folder (X:\EFSTMPWP) taking the free space: removes it. Only that folder
    # at the drive's root and the files directly in it; a link there is removed as a link, never followed.
    param([Parameter(Mandatory=$true)][string]$Letter)
    if($Letter -notmatch '^[A-Za-z]$'){ return $false }
    $dir=('{0}:\{1}' -f $Letter.ToUpperInvariant(),$script:YumWipeFolderName)
    try{
        $di=New-Object IO.DirectoryInfo($dir); if(-not $di.Exists){ return $false }
        if(($di.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){ [IO.Directory]::Delete($dir,$false); return $true }
        foreach($f in @($di.GetFiles())){ try{ $f.Attributes=[IO.FileAttributes]::Normal; $f.Delete() }catch{} }
        try{ $di.Delete($false) }catch{}
        return $true
    }catch{ return $false }
}
function Test-YumFreeSpaceWipeLeftover {
    # Is the fill folder of a wipe on this drive?
    param([string]$Letter)
    if($Letter -notmatch '^[A-Za-z]$'){ return $false }
    try{ return [IO.Directory]::Exists(('{0}:\{1}' -f $Letter.ToUpperInvariant(),$script:YumWipeFolderName)) }catch{ return $false }
}
function Clear-YumFreeSpaceWipeAtStart {
    # 5.29.3 (Q-080): the PC went off, or YUMRAM ended, in the middle of a wipe: its fill folder still takes the drive's free
    # space. YUMRAM remembers the drive while a wipe runs (config WipeDrive) and frees the space at its next start. Returns the
    # drive's letter when it did that, else ''. While Windows' tool still runs nothing is touched: it cleans up itself.
    param([scriptblock]$Running={ @(Get-Process -Name 'cipher' -ErrorAction SilentlyContinue).Count -gt 0 })
    $l=[string]$script:Yum.Config['WipeDrive']; if(-not $l){ return '' }
    if($l -notmatch '^[A-Za-z]$'){ Update-YumConfigValue -Name WipeDrive -Value ''; return '' }
    if(& $Running){ return '' }
    if(-not [IO.Directory]::Exists(('{0}:\' -f $l))){ return '' }   # not plugged in now: asked again at the next start
    $was=Test-YumFreeSpaceWipeLeftover -Letter $l
    if($was){ [void](Remove-YumFreeSpaceWipeLeftover -Letter $l) }
    if(Test-YumFreeSpaceWipeLeftover -Letter $l){ return '' }   # in use or not allowed now: again at the next start
    Update-YumConfigValue -Name WipeDrive -Value ''
    return $(if($was){$l}else{''})
}
function Stop-YumFreeSpaceWipe {
    param($Process,[string]$Letter)
    try{ if($Process -and -not $Process.HasExited){ $Process.Kill(); [void]$Process.WaitForExit(15000) } }catch{}
    return (Remove-YumFreeSpaceWipeLeftover -Letter $Letter)
}
