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
#     double extension (T1036.007), or (5.27.8) ANY program outside the Windows folder whose SHA-256 or MD5 is one of
#     YUMRAM's about 140,000 known-malware fingerprints. Apart from a fingerprint match, signed programs and everything in
#     Program Files are never flagged, so installers and normal apps don't trigger it.
#   - Cheap: one process list every 3 s; each new program file is hashed once (cached per file), and the signature
#     check runs only for programs in those places.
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
    # 5.27.8: every known-malware fingerprint YUMRAM has (all yumram_*.hsb in the threat database, about 140,000, plus
    # Core\Rules), reloaded when a file changes. Kept compact for the always-running worker: each SHA-256 (first 128
    # bits) or MD5 is stored as a Guid - 16 bytes instead of a 64-character string (~4 MB instead of ~25 MB).
    # Returns @{Sha256;Md5} (Dictionary[Guid,string] -> malware name) or $null when there is no list.
    try{
        $at=$script:Yum['GuardHashCheckedAt']
        if($null -ne $script:Yum.GuardHashSet -and $at -and ((Get-Date)-[datetime]$at).TotalSeconds -lt 60){ return $script:Yum.GuardHashSet }   # files looked at once a minute
        $script:Yum['GuardHashCheckedAt']=Get-Date
        $files=@()
        $db=Join-Path $script:Yum.ConfigDirectory 'threat-db'
        if([IO.Directory]::Exists($db)){ $files+=@(Get-ChildItem -LiteralPath $db -File -Filter 'yumram_*.hsb') }
        $own=Join-Path $PSScriptRoot 'Rules'
        if([IO.Directory]::Exists($own)){ $files+=@(Get-ChildItem -LiteralPath $own -File -Filter '*.hsb' -Recurse) }
        if(-not $files.Count){ return $null }
        $stamp=(@($files | Sort-Object FullName | ForEach-Object { '{0}|{1}|{2}' -f $_.FullName,$_.Length,$_.LastWriteTimeUtc.Ticks }) -join ';')
        if($stamp -ne [string]$script:Yum.GuardHashStamp -or $null -eq $script:Yum.GuardHashSet){
            $s256=New-Object 'System.Collections.Generic.Dictionary[guid,string]'
            $md5=New-Object 'System.Collections.Generic.Dictionary[guid,string]'
            $names=New-Object 'System.Collections.Generic.Dictionary[string,string]'   # one copy of each name
            $g=[guid]::Empty
            foreach($f in $files){
                foreach($l in [IO.File]::ReadLines($f.FullName)){
                    $i=$l.IndexOf(':'); if($i -ne 64 -and $i -ne 32){ continue }
                    if(-not [guid]::TryParseExact($l.Substring(0,32),'N',[ref]$g)){ continue }
                    $n=''; $p=$l.Split(':'); if($p.Count -ge 3){ $n=$p[2] }
                    $nn=$null; if(-not $names.TryGetValue($n,[ref]$nn)){ $names[$n]=$n; $nn=$n }
                    if($i -eq 64){ $s256[$g]=$nn } else { $md5[$g]=$nn }
                }
            }
            $script:Yum.GuardHashSet=[pscustomobject]@{Sha256=$s256;Md5=$md5;Count=($s256.Count+$md5.Count)}; $script:Yum.GuardHashStamp=$stamp
        }
        return $script:Yum.GuardHashSet
    }catch{ return $null }
}

function Find-YumGuardKnownMalware {
    # The malware name when the file's SHA-256 or MD5 is a known-malware fingerprint, else $null.
    param([string]$Sha256,[string]$Md5)
    $hs=Get-YumGuardMalwareHashes; if($null -eq $hs){ return $null }
    $g=[guid]::Empty; $n=$null
    if($Sha256 -and $Sha256.Length -eq 64 -and [guid]::TryParseExact($Sha256.Substring(0,32),'N',[ref]$g) -and $hs.Sha256.TryGetValue($g,[ref]$n)){ return $(if($n){$n}else{'known malware'}) }
    if($Md5 -and $Md5.Length -eq 32 -and [guid]::TryParseExact($Md5,'N',[ref]$g) -and $hs.Md5.TryGetValue($g,[ref]$n)){ return $(if($n){$n}else{'known malware'}) }
    return $null
}

function Test-YumGuardFile {
    # $null when the program looks fine; otherwise @{Severity;Why;Sha256;Source}. Cached per path+size+date.
    # 5.27.8: EVERY new program outside the Windows folder is checked against YUMRAM's known-malware fingerprints (a
    # match is High wherever it runs); the signature check stays for programs in places malware drops itself.
    param([Parameter(Mandatory=$true)][string]$Path)
    $win=([string]$env:windir).TrimEnd('\')+'\'
    if($Path.StartsWith($win,[StringComparison]::OrdinalIgnoreCase)){ return $null }
    $risk=Get-YumGuardRisk -Path $Path
    $fi=New-Object IO.FileInfo $Path; if(-not $fi.Exists){ return $null }
    $key=('{0}|{1}|{2}' -f $Path.ToLowerInvariant(),$fi.Length,$fi.LastWriteTimeUtc.Ticks)
    if($script:Yum.GuardCache.ContainsKey($key)){ return $script:Yum.GuardCache[$key] }
    $res=$null
    $sha=''; $md5=''
    if($fi.Length -le 200MB){
        try{ $sha=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{}
        if((Get-YumGuardMalwareHashes) -and $sha){ try{ $md5=(Get-FileHash -LiteralPath $Path -Algorithm MD5 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{} }
    }
    $allowed=@(); try{ $allowed=@($script:Yum.Config['GuardAllowed'] | Where-Object { $_ }) }catch{}
    $known=Find-YumGuardKnownMalware -Sha256 $sha -Md5 $md5
    if($known){
        $where=$(if($risk){' and '+$risk}else{''})
        $res=[pscustomobject]@{Severity='High';Why=('it matches a known malware sample ({0}){1}' -f $known,$where);Sha256=$sha;Source=(Get-YumGuardDownloadSource -Path $Path)}
    }elseif($risk){
        $signed=$false; try{ $signed=((Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop).Status -eq 'Valid') }catch{}
        # 5.28.5: YUMRAM's own updater, running from its update folder in Temp with the exact SHA-256 YUMRAM checked
        # against the signed release list, is not "Worth a look".
        $ownUpdater=$false
        try{ if($sha -and (Get-Command Test-YumUpdateWorkPath -ErrorAction SilentlyContinue) -and (Test-YumUpdateWorkPath -Path $Path) -and (@(Get-YumTrustedUpdateExe) -contains $sha)){ $ownUpdater=$true } }catch{}
        if(-not $signed -and -not $ownUpdater -and -not ($sha -and $allowed -contains $sha)){
            $sev=if($risk -match 'double extension'){'High'}else{'Medium'}
            $res=[pscustomobject]@{Severity=$sev;Why=('it is not signed by its maker and '+$risk);Sha256=$sha;Source=(Get-YumGuardDownloadSource -Path $Path)}
        }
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

function Get-YumGuardProgramPath {
    # The program file of a process, asked with limited rights only: during a game nothing reads into the game or its helpers.
    param([int]$Id)
    try{ return [string][YumRamProcActivity]::ImagePath($Id) }catch{ return '' }
}

function Test-YumGuardWaitingPrograms {
    # 5.29.3: programs that started while Guard waited for a game, also those that have ended since. Until now they were never
    # checked, though the Guard line said "afterwards". A few per tick. In memory only: they are forgotten when YUMRAM closes.
    param([int]$Most=8)
    $w=$script:Yum['GuardWaitPrograms']; if($null -eq $w -or -not $w.Count){ return 0 }
    $n=0
    foreach($path in @(@($w.Keys) | Select-Object -First $Most)){
        $id=[int]$w[$path]; $w.Remove($path); $n++
        try{
            $script:Yum.GuardChecked=[int]$script:Yum.GuardChecked+1
            $v=Test-YumGuardFile -Path $path
            if($null -ne $v){ if((Get-YumGuardProgramPath -Id $id) -ne $path){ $id=0 }; [void](Add-YumGuardAlert -Path $path -Name ([IO.Path]::GetFileName($path)) -ProcessId $id -Verdict $v) }   # 0 = it has ended; its number may belong to another program by now
        }catch{}
    }
    return $n
}

function Invoke-YumGuardTick {
    # Called by the controller worker every second; does its work every 3 s.
    if($script:Yum.Config['GuardEnabled'] -eq $false){ try{ Stop-YumFileGuard }catch{}; return }
    if(((Get-Date)-[datetime]$script:Yum.LastGuardTick).TotalSeconds -lt 3){ return }
    $script:Yum.LastGuardTick=Get-Date
    try{ Invoke-YumFileGuardTick }catch{ try{ Write-YumLogException -Context 'Real-time file check tick failed' -Exception $_.Exception }catch{} }   # 5.28.4 (#11)
    $wait=$false; try{ $wait=[bool](Test-YumGuardWait) }catch{}
    if($null -eq $script:Yum['GuardWaitPrograms']){ $script:Yum['GuardWaitPrograms']=@{} }
    if(-not $wait){ [void](Test-YumGuardWaitingPrograms) }
    $known=$script:Yum.GuardKnown; $first=($known.Count -eq 0)
    $now=@{}
    foreach($p in [Diagnostics.Process]::GetProcesses()){
        try{
            $id=$p.Id; $now[$id]=$true
            if($first -or $known.ContainsKey($id) -or $id -le 4){ continue }
            $path=Get-YumGuardProgramPath -Id $id
            if($wait){ if($path -and $script:Yum['GuardWaitPrograms'].Count -lt 500){ $script:Yum['GuardWaitPrograms'][$path]=$id }; continue }   # a game is played: only noted, checked afterwards
            if(-not $path){ try{ $path=$p.MainModule.FileName }catch{} }
            if(-not $path){ continue }
            $script:Yum.GuardChecked=[int]$script:Yum.GuardChecked+1
            $v=Test-YumGuardFile -Path $path
            if($null -ne $v){ [void](Add-YumGuardAlert -Path $path -Name ([IO.Path]::GetFileName($path)) -ProcessId $id -Verdict $v) }
        }catch{} finally{ $p.Dispose() }
    }
    $script:Yum.GuardKnown=$now
    if($wait){ return }
    # 5.28.3 (user: "threat scan is picking up the program it should never"): a warning whose program has stopped and
    # whose file is gone has nothing left to stop or quarantine (short-lived helpers in Temp, e.g. installers or YUMRAM's
    # own test builds) - it drops off the list by itself; the log keeps the record.
    $a=$script:Yum.GuardAlerts
    foreach($x in @($a.ToArray())){
        try{ if(([int]$x.ProcessId -le 0 -or -not $now.ContainsKey([int]$x.ProcessId)) -and -not [IO.File]::Exists([string]$x.Path)){ $a.Remove($x); try{ Write-YumLog ('Guard: {0} ended and its file is gone - warning cleared.' -f $x.Path) }catch{} } }catch{}
    }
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

# ------------------------------------------------------------------ 5.28.4 (GitHub #11): real-time file check
# New files are checked the moment they land, before anyone opens them - the on-access layer #11 asks for, in user mode.
# Research (GitHub #11, workstream D): blocking a file before Windows opens it needs a kernel minifilter (driver signing
# by Microsoft, a separate major project) or WESP (preview, Microsoft Virus Initiative members only); an AMSI provider
# only sees scripts as they run. What user mode can do well: Windows' own change notifications (no polling) on the
# places malware arrives - Downloads, the desktop, temporary folders, the Public folder and the Startup folders -
# limited to programs, scripts, installers, disk images and archives, and checked with YUMRAM's full scanner (the same
# rules and fingerprints as a scan). Files are checked once they stop changing (a download in progress is not read).
#   - Exact known-malware fingerprint (SHA-256): moved to quarantine at once (restorable) - no false alarms possible
#     short of a hash collision. Turn off with GuardAutoQuarantine=false.
#   - A rule match: a Guard alert with a one-click Quarantine - rules can misfire on legitimate installers, so YUMRAM
#     never moves those by itself.
#   - The scanner loads on the first new file (about 6 s, ~30 MB) in its own low-priority thread and is freed after
#     10 quiet minutes. Install storms are capped; while a game runs, files wait until it closes.
#   - Microsoft Defender keeps scanning too; this reads files only after they are written, so the two don't collide.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }
$script:YumFileGuardExtensions=@('.exe','.dll','.scr','.com','.pif','.cpl','.sys','.msi','.msix','.appx','.appxbundle','.bat','.cmd','.ps1','.psm1','.vbs','.vbe','.js','.jse','.wsf','.wsh','.hta','.jar','.lnk','.url','.iso','.img','.vhd','.vhdx','.zip','.rar','.7z','.gz','.tar','.cab','.docm','.xlsm','.pptm','.one','.chm','.reg')
$script:YumFileGuardIdleMinutes=10; $script:YumFileGuardMaxPer10Min=400

function Initialize-YumFileWatchType {
    if('YumFileWatch' -as [type]){ return }
    Add-YumCompiledType -TypeName 'YumFileWatch' -Source @'
using System; using System.IO; using System.Threading; using System.Collections.Generic; using System.Runtime.InteropServices;
public sealed class YumFileWatch : IDisposable {
    [StructLayout(LayoutKind.Sequential)] struct BasicInfo { public long Created, Accessed, Written, Changed; public uint Attributes; }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateFileW(string p, uint access, uint share, IntPtr sec, uint how, uint flags, IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandleEx(IntPtr h, int what, out BasicInfo i, int size);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    // A file moved or renamed here keeps its old dates; Windows notes the move itself in a fourth one. Only that is read.
    public static DateTime ChangedUtc(string p) {
        IntPtr h = CreateFileW(p, 0x80, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero); if (h == new IntPtr(-1)) return DateTime.MinValue;
        try { BasicInfo i; return GetFileInformationByHandleEx(h, 0, out i, Marshal.SizeOf(typeof(BasicInfo))) && i.Changed > 0 ? DateTime.FromFileTimeUtc(i.Changed) : DateTime.MinValue; }
        catch { return DateTime.MinValue; } finally { CloseHandle(h); }
    }
    readonly List<FileSystemWatcher> _w = new List<FileSystemWatcher>();
    readonly Dictionary<string, DateTime> _pending = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
    readonly object _lock = new object();
    readonly HashSet<string> _ext;
    readonly List<string> _folders = new List<string>(); readonly List<bool> _sub = new List<bool>();
    volatile bool _closed, _catching;
    public long Events, Dropped, Overflows;
    public YumFileWatch(string[] folders, bool[] subdirs, string[] extensions) {
        _ext = new HashSet<string>(extensions, StringComparer.OrdinalIgnoreCase);
        for (int i = 0; i < folders.Length; i++) {
            string f = folders[i];
            if (string.IsNullOrEmpty(f) || !Directory.Exists(f)) continue;
            try {
                var w = new FileSystemWatcher(f);
                w.IncludeSubdirectories = subdirs[i];
                w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size;
                w.InternalBufferSize = 65536;
                w.Created += OnEvent; w.Changed += OnEvent; w.Renamed += OnRenamed;
                w.Error += delegate(object s, ErrorEventArgs e) { Interlocked.Increment(ref Overflows); };
                w.EnableRaisingEvents = true;
                _w.Add(w); _folders.Add(f); _sub.Add(subdirs[i]);
            } catch { }
        }
    }
    public string[] Folders { get { return _folders.ToArray(); } }
    public int Pending { get { lock (_lock) { return _pending.Count; } } }
    void OnRenamed(object s, RenamedEventArgs e) { Add(e.FullPath); }
    void OnEvent(object s, FileSystemEventArgs e) { Add(e.FullPath); }
    public void Add(string p) {
        Interlocked.Increment(ref Events);
        string ext;
        try { ext = Path.GetExtension(p); } catch { return; }
        if (string.IsNullOrEmpty(ext) || !_ext.Contains(ext)) return;
        lock (_lock) {
            if (_pending.Count >= 5000 && !_pending.ContainsKey(p)) { Dropped++; return; }
            _pending[p] = DateTime.UtcNow;   // every change restarts the quiet time
        }
    }
    // Paths that have not changed for quietMs (a download or copy still being written is left for later).
    public string[] TakeSettled(int quietMs) {
        DateTime now = DateTime.UtcNow; var r = new List<string>();
        lock (_lock) {
            foreach (var kv in _pending) if ((now - kv.Value).TotalMilliseconds >= quietMs) r.Add(kv.Key);
            foreach (string k in r) _pending.Remove(k);
        }
        return r.ToArray();
    }
    // 5.29.3: files that waited for a game when YUMRAM or the PC was closed: everything here that is new, changed or moved since then
    // waits again. In its own low-priority thread; links to other folders are not followed.
    public bool CatchingUp { get { return _catching; } }
    public void CatchUp(DateTime sinceUtc) {
        _catching = true;
        var t = new Thread(delegate() {
            try {
                for (int i = 0; i < _folders.Count && !_closed; i++) {
                    var todo = new Stack<string>(); todo.Push(_folders[i]);
                    while (todo.Count > 0 && !_closed) {
                        var d = new DirectoryInfo(todo.Pop());
                        try { foreach (var f in d.EnumerateFiles()) { if (_closed) return; if (!_ext.Contains(f.Extension)) continue; if (f.CreationTimeUtc >= sinceUtc || f.LastWriteTimeUtc >= sinceUtc || ChangedUtc(f.FullName) >= sinceUtc) Add(f.FullName); } } catch { }
                        if (!_sub[i]) continue;
                        try { foreach (var s in d.EnumerateDirectories()) if ((s.Attributes & FileAttributes.ReparsePoint) == 0) todo.Push(s.FullName); } catch { }
                    }
                }
            } catch { } finally { _catching = false; }
        });
        t.IsBackground = true; t.Priority = ThreadPriority.Lowest; t.Start();
    }
    public void Dispose() { _closed = true; foreach (var w in _w) { try { w.EnableRaisingEvents = false; w.Dispose(); } catch { } } _w.Clear(); }
}
'@
}

function Get-YumFileGuardFolders {
    # The places malware arrives: @(@{Path;Sub}). Downloads from the user's own shell folder setting (it can be moved).
    $dl=''; try{ $k=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'); if($k){ $dl=[Environment]::ExpandEnvironmentVariables([string]$k.GetValue('{374DE290-123F-4565-9164-39C4925E467B}','',[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)); $k.Close() } }catch{}
    if(-not $dl){ $dl=Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads' }
    $pub=''; try{ $pub=[Environment]::GetEnvironmentVariable('PUBLIC') }catch{}
    $list=@(
        @{Path=$dl;Sub=$true},
        @{Path=[Environment]::GetFolderPath('Desktop');Sub=$false},   # top level only: folders on the desktop are often the user's own projects
        @{Path=[IO.Path]::GetTempPath().TrimEnd('\');Sub=$true},
        @{Path=[Environment]::GetFolderPath('Startup');Sub=$false},
        @{Path=[Environment]::GetFolderPath('CommonStartup');Sub=$false}
    )
    if($pub){ $list+=@{Path=$pub;Sub=$true} }
    $seen=@{}; $out=@()
    foreach($f in $list){ $p=[string]$f.Path; if(-not $p -or $seen.ContainsKey($p.ToLowerInvariant())){ continue }; $seen[$p.ToLowerInvariant()]=$true; $out+=[pscustomobject]$f }
    return @($out)
}

function Test-YumFileGuardCandidate {
    # Should this changed file be scanned? '' = yes; otherwise why not (tests use it).
    param([string]$Path,[string[]]$Exclude=@())
    if([string]::IsNullOrWhiteSpace($Path)){ return 'no path' }
    foreach($x in $Exclude){ if($x -and $Path.StartsWith($x.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ return 'YUMRAM''s own folder' } }
    $ext=''; try{ $ext=[IO.Path]::GetExtension($Path) }catch{ return 'bad name' }
    if($script:YumFileGuardExtensions -notcontains $ext.ToLowerInvariant()){ return 'not a kind malware uses' }
    $fi=$null; try{ $fi=New-Object IO.FileInfo $Path }catch{ return 'bad name' }
    if(-not $fi.Exists){ return 'gone' }
    if($fi.Length -le 0){ return 'empty' }
    if($fi.Length -gt 200MB){ return 'over 200 MB' }
    if(($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){ return 'a link' }
    if(($fi.Attributes -band [IO.FileAttributes]::Offline) -ne 0 -or ([int]$fi.Attributes -band 0x400000) -ne 0){ return 'online-only' }
    # 5.29.0: YUMRAM's own update while it unpacks - only that folder, only files unchanged since the signed check.
    try{ if((Get-Command Test-YumOwnUpdateFile -ErrorAction SilentlyContinue) -and (Test-YumOwnUpdateFile -Path $Path)){ return 'YUMRAM''s own checked update' } }catch{}
    return ''
}

function Get-YumFileGuardExclusions {
    $x=@()
    try{ $x+=[string]$script:Yum.ConfigDirectory }catch{}
    try{ $x+=[string]$script:Yum.Root }catch{}
    try{ $x+=(Get-YumClamAvPaths).Quarantine }catch{}
    return @($x | Where-Object { $_ })
}

function Start-YumFileGuardScan {
    # Scans the files in the file guard's own runspace (kept between batches so the scanner loads once).
    param([string[]]$Paths)
    $fg=$script:Yum['FileGuard']
    if($null -eq $fg.Runspace){
        $rs=[runspacefactory]::CreateRunspace(); $rs.ApartmentState='MTA'; $rs.ThreadOptions='ReuseThread'; $rs.Open(); $fg.Runspace=$rs
    }
    $ps=[powershell]::Create(); $ps.Runspace=$fg.Runspace
    [void]$ps.AddScript({
        param([string]$Root,$Y,[string[]]$Paths,[bool]$AutoQuarantine)
        try{ [void][YumRamBackground]::Enter() }catch{}
        if(-not (Get-Command Test-YumScanFile -ErrorAction SilentlyContinue)){ foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\ClamAv.ps1','Core\YumScan.ps1'){ . (Join-Path $Root $m) } }
        $script:Yum=$Y
        $out=New-Object System.Collections.ArrayList
        foreach($p in $Paths){
            $hits=@(); try{ $hits=@(Test-YumScanFile -Path $p) }catch{ [void]$out.Add([pscustomobject]@{Path=$p;Error=$_.Exception.Message}); continue }
            if(-not $hits.Count){ [void]$out.Add([pscustomobject]@{Path=$p;Clean=$true}); continue }
            $sha=''; try{ $sha=(Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant() }catch{}
            $hash=@($hits | Where-Object { [string]$_.Layer -eq 'hash' } | Select-Object -First 1)
            $top=$(if($hash.Count){ $hash[0] }else{ $hits[0] })
            $q=$null
            if($AutoQuarantine -and $hash.Count -and $sha){ $q=Move-YumToQuarantine -Path $p -Threat ('YUMRAM real-time check: '+[string]$top.Threat) -Sha256 $sha }
            [void]$out.Add([pscustomobject]@{Path=$p;Threat=[string]$top.Threat;Layer=[string]$top.Layer;Sha256=$sha;Quarantined=[bool]($q -and $q.Success);Message=$(if($q){[string]$q.Message}else{''})})
        }
        return $out
    }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument([string[]]$Paths).AddArgument([bool]($script:Yum.Config['GuardAutoQuarantine'] -ne $false))
    $fg.Job=@{Ps=$ps;Handle=$ps.BeginInvoke();Paths=$Paths;Started=[datetime]::UtcNow}
}

function Complete-YumFileGuardScan {
    # Turns finished results into Guard alerts (a rule match) or quarantine notices (known malware, already moved).
    param($Results)
    $fg=$script:Yum['FileGuard']
    foreach($r in @($Results)){
        if($null -eq $r){ continue }
        if($r.PSObject.Properties['Clean']){ $fg.Checked=[int]$fg.Checked+1; continue }
        if($r.PSObject.Properties['Error']){
            # Still being written or locked: try again a few times (a big download finishing, an installer at work).
            $n=0; if($fg.Retry.ContainsKey($r.Path)){ $n=[int]$fg.Retry[$r.Path] }
            if($n -lt 5){ $fg.Retry[$r.Path]=$n+1; try{ $fg.Watch.Add([string]$r.Path) }catch{} } else { [void]$fg.Retry.Remove($r.Path) }
            continue
        }
        $fg.Checked=[int]$fg.Checked+1; [void]$fg.Retry.Remove($r.Path)
        $name=[IO.Path]::GetFileName([string]$r.Path)
        if($r.Quarantined){
            [void]$script:Yum.GuardNotices.Add([pscustomobject]@{Time=Get-Date;Path=[string]$r.Path;Name=$name;Threat=[string]$r.Threat;Shown=$false})
            try{ Write-YumLog ('Real-time check: {0} is known malware ({1}) - moved to quarantine.' -f $r.Path,$r.Threat) }catch{}
            continue
        }
        $allowed=@(); try{ $allowed=@($script:Yum.Config['GuardAllowed'] | Where-Object { $_ }) }catch{}
        if($r.Layer -ne 'hash' -and $r.Sha256 -and $allowed -contains [string]$r.Sha256){ continue }   # "It's mine" earlier (a fingerprint match is never waved through)
        $src=''; try{ $src=Get-YumGuardDownloadSource -Path ([string]$r.Path) }catch{}
        $why=$(if($r.Layer -eq 'hash'){ 'it is known malware ({0})' -f $r.Threat }else{ 'YUMRAM''s scanner found {0} in it' -f $r.Threat })
        [void](Add-YumGuardAlert -Path ([string]$r.Path) -Name $name -ProcessId 0 -Verdict ([pscustomobject]@{Severity=$(if($r.Layer -eq 'heuristic'){'Medium'}else{'High'});Why=$why;Sha256=[string]$r.Sha256;Source=$src}))
    }
}

function Stop-YumFileGuard {
    # 5.28.8: never waits for a batch. Ps.Stop() (and Dispose of a busy pipeline or runspace) waits until the scan
    # reaches a point where it can stop - a file stuck on a slow or hung drive could hold the Guard worker (real-time
    # checks, ransomware guard, alerts) for as long as it took. The batch is asked to stop and set aside; its pipeline
    # and runspace are freed by a later tick once it has stopped (Clear-YumFileGuardAbandoned). The next batch gets a
    # fresh runspace.
    $fg=$script:Yum['FileGuard']; if($null -eq $fg){ return }
    try{ if($fg.Watch){ $fg.Watch.Dispose() } }catch{}; $fg.Watch=$null
    if($fg.Job -or $fg.Runspace){
        $ps=$null; if($fg.Job){ $ps=$fg.Job.Ps }
        if($ps){ try{ [void]$ps.BeginStop($null,$null) }catch{} }
        Get-YumFileGuardAbandoned | ForEach-Object { [void]$_.Add([pscustomobject]@{Ps=$ps;Runspace=$fg.Runspace;Since=[datetime]::UtcNow}) }
    }
    $fg.Job=$null; $fg.Runspace=$null
    Clear-YumFileGuardAbandoned
}

function Get-YumFileGuardAbandoned {
    # The batches Stop-YumFileGuard set aside (a list kept on $script:Yum so every tick sees the same one).
    if($null -eq $script:Yum['FileGuardAbandoned']){ $script:Yum['FileGuardAbandoned']=New-Object System.Collections.ArrayList }
    return ,$script:Yum['FileGuardAbandoned']
}

function Clear-YumFileGuardAbandoned {
    # Frees a set-aside batch once it has stopped - never waits for one that has not. Returns how many are still busy.
    $list=Get-YumFileGuardAbandoned
    foreach($e in @($list)){
        $state=''; try{ if($e.Ps){ $state=[string]$e.Ps.InvocationStateInfo.State } }catch{}
        if($e.Ps -and $state -notin @('Stopped','Completed','Failed','NotStarted','Disconnected')){ continue }
        try{ if($e.Ps){ $e.Ps.Dispose() } }catch{}
        try{ if($e.Runspace){ $e.Runspace.Dispose() } }catch{}
        [void]$list.Remove($e)
    }
    return $list.Count
}

function Set-YumFileGuardWaiting {
    # 5.29.3 (Q-082): files that arrive during a game wait in memory only, so they were never checked when YUMRAM or the PC was
    # closed first. While any wait, config.json holds since when - a time only, no file name - and the next start looks again.
    param([bool]$Waiting)
    $has=-not [string]::IsNullOrEmpty([string]$script:Yum.Config['GuardWaitingSince'])
    if($Waiting -and -not $has){ Update-YumConfigValue -Name 'GuardWaitingSince' -Value ([datetime]::UtcNow.AddMinutes(-1).ToString('o',[Globalization.CultureInfo]::InvariantCulture)) }
    elseif(-not $Waiting -and $has){ Update-YumConfigValue -Name 'GuardWaitingSince' -Value '' }
}

function Start-YumFileGuardCatchUp {
    # At the start: files were still waiting when YUMRAM last closed. $true when it looks for them.
    param($Watch)
    $s=[string]$script:Yum.Config['GuardWaitingSince']; if(-not $s){ return $false }
    $at=[datetime]::MinValue
    if(-not [datetime]::TryParse($s,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$at)){ Set-YumFileGuardWaiting -Waiting $false; return $false }
    $Watch.CatchUp($at.ToUniversalTime())
    Write-YumLog 'Real-time file check: files were still waiting when YUMRAM last closed - looking for them now.'
    return $true
}

function Invoke-YumFileGuardTick {
    # Called from the Guard tick (controller worker, every 3 s).
    if($script:Yum.Config['GuardEnabled'] -eq $false -or $script:Yum.Config['GuardFiles'] -eq $false){ Stop-YumFileGuard; return }
    if($null -eq $script:Yum['FileGuard']){ $script:Yum['FileGuard']=@{Watch=$null;Runspace=$null;Job=$null;Checked=0;Retry=@{};LastWork=[datetime]::UtcNow;Window=[datetime]::UtcNow;InWindow=0;CapLogged=$false;Exclude=@()} }
    $fg=$script:Yum['FileGuard']
    if(@(Get-YumFileGuardAbandoned).Count){ $null=Clear-YumFileGuardAbandoned }
    if($null -eq $fg.Watch){
        Initialize-YumFileWatchType
        $folders=@(Get-YumFileGuardFolders)
        $fg.Watch=New-Object YumFileWatch(([string[]]@($folders | ForEach-Object { [string]$_.Path })),([bool[]]@($folders | ForEach-Object { [bool]$_.Sub })),([string[]]$script:YumFileGuardExtensions))
        $fg.Exclude=@(Get-YumFileGuardExclusions)
        try{ Write-YumLog ('Real-time file check on: {0}.' -f ($fg.Watch.Folders -join '; ')) }catch{}
        try{ [void](Start-YumFileGuardCatchUp -Watch $fg.Watch) }catch{ Write-YumLogException -Context 'Looking for waiting files failed' -Exception $_.Exception }
    }
    # A finished batch.
    if($fg.Job -and $fg.Job.Handle.IsCompleted){
        $res=$null; try{ $res=$fg.Job.Ps.EndInvoke($fg.Job.Handle) }catch{ try{ Write-YumLogException -Context 'Real-time file check failed' -Exception $_.Exception }catch{} }
        try{ $fg.Job.Ps.Dispose() }catch{}; $fg.Job=$null; $fg.LastWork=[datetime]::UtcNow
        Complete-YumFileGuardScan -Results @($res)
    }
    if($fg.Job){
        if(([datetime]::UtcNow-[datetime]$fg.Job.Started).TotalMinutes -gt 5){ try{ Write-YumLog 'Real-time file check: a batch took over 5 minutes - stopped.' }catch{}; Stop-YumFileGuard }   # watchdog
        return
    }
    # Idle: free the scanner after a quiet while (also during a game).
    if($fg.Runspace -and ([datetime]::UtcNow-[datetime]$fg.LastWork).TotalMinutes -ge $script:YumFileGuardIdleMinutes){ try{ $fg.Runspace.Dispose() }catch{}; $fg.Runspace=$null }
    try{ if(Test-YumGuardWait){ if($fg.Watch.Pending -gt 0){ Set-YumFileGuardWaiting -Waiting $true }; return } }catch{}   # files wait (in the watch list) until the game closes, an hour at most
    $todo=@()
    foreach($p in @($fg.Watch.TakeSettled(2000))){ if(-not (Test-YumFileGuardCandidate -Path $p -Exclude $fg.Exclude)){ $todo+=$p } }
    if(([datetime]::UtcNow-[datetime]$fg.Window).TotalMinutes -ge 10){ $fg.Window=[datetime]::UtcNow; $fg.InWindow=0; $fg.CapLogged=$false }
    if($todo.Count){
        $room=[Math]::Max(0,$script:YumFileGuardMaxPer10Min-[int]$fg.InWindow)
        if($todo.Count -gt $room){ if(-not $fg.CapLogged){ $fg.CapLogged=$true; try{ Write-YumLog ('Real-time file check: over {0} new files in 10 minutes (an install or unpacking) - the rest are left to the next scan.' -f $script:YumFileGuardMaxPer10Min) }catch{} }; $todo=@($todo | Select-Object -First $room) }
        if($todo.Count){ $fg.InWindow=[int]$fg.InWindow+$todo.Count; Start-YumFileGuardScan -Paths ([string[]]$todo); return }
    }
    if($fg.Watch.Pending -eq 0 -and -not $fg.Watch.CatchingUp){ Set-YumFileGuardWaiting -Waiting $false }   # nothing waits any more
}

function Get-YumPcStateText {
    # For a log line: how busy this PC is now. The processor figure is YUMRAM's last reading, not a new one.
    $cpu='not read yet'; try{ $s=$script:Yum.TelemetryCache['Snapshot']; if($null -ne $s -and $null -ne $s.CPU){ $cpu='{0:N0} %' -f [double]$s.CPU } }catch{}
    $free='not read'; try{ $m=Get-YumMemoryTelemetry; if($null -ne $m){ $free='{0:N0} MB' -f ([double]$m.AvailableBytes/1MB) } }catch{}
    return ('processor {0}, free memory {1}' -f $cpu,$free)
}

function Write-YumStartCheck {
    # 5.29.3 (open problems 3 and 31): 30 seconds after YUMRAM started one line says how far it is, and at 60 seconds another
    # one when the ransomware guard isn't on yet. A test machine that is lost early then still leaves something to go by.
    param([double]$Age=([datetime]::Now-[Diagnostics.Process]::GetCurrentProcess().StartTime).TotalSeconds)
    $told=[int]$script:Yum['StartCheckTold']; if($told -ge 2 -or $Age -lt 30 -or ($told -eq 1 -and $Age -lt 60)){ return }
    $guard=$(if($script:Yum.Config['RansomGuard'] -eq $false){'switched off'}elseif($null -ne $script:Yum['RansomGuardObject']){'on'}elseif([string]$script:Yum['RansomGuardProblem']){'did not start'}elseif([bool]$script:Yum['RansomGuardTried']){'starting'}elseif($null -ne $script:Yum['RansomGuardStart']){'waits for its 20 seconds'}else{'not asked for yet'})
    if($told -eq 1){ $script:Yum['StartCheckTold']=2; if($guard -in 'on','switched off'){ return } }else{ $script:Yum['StartCheckTold']=$(if($Age -ge 60){2}else{1}) }
    Write-YumLog ('Start check: {0:N0} s after the start the window''s timer had {1} turns. Ransomware guard: {2}. This PC: {3}.' -f $Age,[long]$script:Yum['WindowTicks'],$guard,(Get-YumPcStateText))
}

function Write-YumWindowStandstill {
    # 5.29.3 (open problems 3, 17 and 31): called by the controller worker every second. The window's own meter
    # (Start-YumUiLagProbe) has a turn every 250 ms; a question that waits for an answer doesn't stop it. With no turn for 5
    # seconds the window can't react: that goes to the log while it lasts, with what the window was doing, and when it is over.
    # Before this it was known only afterwards, or never when YUMRAM or the PC was ended meanwhile. Three rounds in a row, so
    # a PC that just woke up doesn't count. Nothing is changed or restarted here.
    param([int]$LateMs=5000,[int]$Rounds=3,[int]$MaxNotes=20)
    $p=$script:Yum['UiLagProbe']; if($null -eq $p){ return }
    if($null -eq $script:Yum['WindowStill']){ $script:Yum['WindowStill']=@{Rounds=0;Worst=0L;Told=$false;Notes=0} }
    $s=$script:Yum['WindowStill']; $late=[long]$p.Clock.ElapsedMilliseconds-[long]$p.Last-[long]$p.Interval
    if($late -lt $LateMs){
        if($s.Told){ Write-YumLog ('Window: answers again after about {0:N0} s.' -f ($s.Worst/1000)) }
        $s.Told=$false; $s.Rounds=0; $s.Worst=0L; return
    }
    $s.Rounds=[int]$s.Rounds+1; $s.Worst=[Math]::Max([long]$s.Worst,$late)
    if($s.Told -or $s.Rounds -lt $Rounds -or [int]$s.Notes -ge $MaxNotes){ return }
    $s.Told=$true; $s.Notes=[int]$s.Notes+1
    $what=$(if([bool]$script:Yum['WindowTickBusy']){'its regular turn, step '+[string]$script:Yum['WindowStep']}else{'something else than its regular turn (last step '+[string]$script:Yum['WindowStep']+')'})
    Write-YumLog ('Window: no answer for {0:N0} s. Busy with {1}, page {2}. This PC: {3}.' -f ($late/1000),$what,[string]$script:Yum['CurrentPage'],(Get-YumPcStateText))
}

function Invoke-YumWindowWatch {
    # 5.29.3 (Q-021): called by the controller worker every second. The window's timer starts the ransomware guard and
    # shows every notice; when it stands still the window looks normal and nothing tells you. So this part, which runs
    # apart from the window, looks whether the timer still has its turns (WindowTickUtc, UI\MainWindow.ps1) and starts it
    # again when not - with a line in the log each time, never silently.
    # Not a stopped timer: a turn still going on (WindowTickBusy: a question waits for an answer), and the first seconds
    # after the PC slept - it must stand still for 20 rounds of this loop as well as 60 seconds.
    # Stop and Start only take the timer's own locks, so they are used from here without waiting for the window.
    param([int]$StillSeconds=60,[int]$Rounds=20,[int]$MaxRestarts=5)
    $timer=$script:Yum['UiTimer']; $at=$script:Yum['WindowTickUtc']
    if($null -eq $timer -or $null -eq $at){ return }
    if($null -eq $script:Yum['WindowWatch']){ $script:Yum['WindowWatch']=@{SinceUtc=[datetime]::UtcNow;Still=0;Restarts=0;RestartTurns=-1L;GaveUp=$false;Told1=$false;Told10=$false} }
    $w=$script:Yum['WindowWatch']; $turns=[long]$script:Yum['WindowTicks']; $still=([datetime]::UtcNow-[datetime]$at).TotalSeconds
    if([bool]$script:Yum['WindowTickBusy']){ $w.Still=0; return }
    if($still -lt $StillSeconds){
        $w.Still=0
        if($w.RestartTurns -ge 0 -and $turns -gt $w.RestartTurns){ Write-YumLog ('Window timer: running again after the restart ({0} turns so far).' -f $turns); $w.RestartTurns=-1L; $w.GaveUp=$false }
        # Two lines per start that say it is alive: what a test or a look at the log needs ("the process runs" is not enough).
        $age=([datetime]::UtcNow-[datetime]$w.SinceUtc).TotalMinutes
        if(-not $w.Told1 -and $age -ge 1){ $w.Told1=$true; Write-YumLog ('Window timer: running, {0} turns in the first minute.' -f $turns) }
        elseif(-not $w.Told10 -and $age -ge 10){ $w.Told10=$true; Write-YumLog ('Window timer: running, {0} turns in the first 10 minutes.' -f $turns) }
        return
    }
    $w.Still=[int]$w.Still+1
    if($w.Still -lt $Rounds){ return }
    $w.Still=0
    if($w.GaveUp){
        # The timer that keeps an open Security page up to date is the one that stopped: the window is asked directly.
        $call=$script:Yum['SecurityLiveCall']; $win=$script:Yum['Window']
        if($null -ne $call -and $null -ne $win){ try{ [void]$win.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background,[Delegate]$call) }catch{} }
        return
    }
    if([int]$w.Restarts -ge $MaxRestarts){ $w.GaveUp=$true; Write-YumLog ('Window timer: stopped again after {0} restarts - not tried again. The Security page offers Restart YUMRAM.' -f $w.Restarts); return }
    $w.Restarts=[int]$w.Restarts+1; $w.RestartTurns=$turns
    $probe=0; try{ $probe=[int]$script:Yum['UiLagProbe'].Ticks }catch{}
    Write-YumLog ('Window timer: STOPPED - no turn for {0:N0} s after {1} turns (the window''s other timer: {2} turns in its current 5 minutes). Restart {3}.' -f $still,$turns,$probe,$w.Restarts)
    $timer.Stop(); $timer.Start()
}
