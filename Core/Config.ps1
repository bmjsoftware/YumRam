# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
function New-YumRamRuntime {
    [ordered]@{
        Root = $script:Root
        # 5.28.4 (#16): settings/data and the user's own YUMRAM folder (YUMRAM.exe, updates). Not Root only in the
        # admin-only copy that the no-prompt start runs.
        ConfigDirectory = $(if((Get-Variable -Name DataRoot -Scope Script -ValueOnly -ErrorAction SilentlyContinue)){$script:DataRoot}else{$script:Root})
        InstallRoot = $(if((Get-Variable -Name DataRoot -Scope Script -ValueOnly -ErrorAction SilentlyContinue)){$script:DataRoot}else{$script:Root})
        ConfigFile = $null
        StateFile = $null
        IntelligenceDbFile = $null
        IntelligenceDb = $null
        IntelligenceIdentityCache = @{}
        IntelligenceViewRevision = 0
        ManualOrganizationsCache = $null
        ManualOrganizationsCachePath = ''
        ManualOrganizationsCacheStampUtc = [datetime]::MinValue
        ManualOrganizationsCheckedAt = [datetime]::MinValue
        Config = $null
        Window = $null
        Ui = $null
        IntelligenceWindow = $null
        TelemetryTimer = $null
        GpuTimer = $null
        GameTimer = $null
        ControllerTimer = $null
        ControllerPowerShell = $null
        ControllerAsync = $null
        ControllerRunspace = $null
        ControllerStopEvent = $null
        ControllerHeartbeatUtc = [datetime]::MinValue
        MonitoringActive = $false
        ControllerBackoffSeconds = 0.0
        GlobalRetention = $null
        ReachableEstimate = $null
        ReachableEstimateUtc = [datetime]::MinValue
        ControllerWakeEvent = (New-Object System.Threading.AutoResetEvent($false))
        ReclaimRequest = $null
        ReclaimRequestedAt = [datetime]::MinValue
        ReclaimTaken = $false   # 5.15: request taken by the worker, reclaim not yet flagged running (closes a busy-state gap)
        MainFrame = $null
        TrayIcon = $null
        TrayMenu = $null
        TrayMenuMonitor = $null
        TrayMenuFreeRam = $null
        TrayIconHandle = [IntPtr]::Zero
        TrayLastKey = ''
        TrayHintShown = $false
        TrayReclaimPending = $false
        Pages = @{}
        CurrentPage = 'Overview'
        PageFrame = $null
        PendingPage = $null
        NavLoopDepth = 0
        SidebarCompact = $false
        SidebarPinnedByUser = $false
        Hotkey = $null
        HotkeyText = ''
        HotkeyStatus = 'Off'
        FreedStats = $null
        LastStatReclaimKey = ''
        LastPausedMemoryRead = [datetime]::MinValue
        LastLiveReadingsRead = [datetime]::MinValue
        LiveCpu = $null
        LiveGpuBusy = 0.0
        LastSideScanRead = [datetime]::MinValue
        LastDiskAutoCheck = [datetime]::MinValue
        # 5.27.5: these timer keys were read as [datetime] before anything set them. [datetime]$null throws, so the
        # ClamAV background work (daily list update, download checks), the open Wi-Fi watch, health reminders, the health
        # link and the sidebar badges failed on every tick - unnoticed while tests had left logging off.
        LastClamBg = [datetime]::MinValue
        LastWifiWatch = [datetime]::MinValue
        LastHealthReminderTick = [datetime]::MinValue
        LastHealthLink = [datetime]::MinValue
        NavBadgeRefresh = [datetime]::MinValue
        VramSampler = $null
        LiveSampler = $null
        LastCpuBalanceUi = [datetime]::MinValue
        WindowLookRegistered = $false
        LastVramWatch = [datetime]::MinValue
        VramWarnedPid = 0
        LastAutoUpdateTick = [datetime]::MinValue
        LastUpdateCheckAsk = [datetime]::MinValue
        LastUserInput = [datetime]::MinValue
        UpdateDownloadPs = $null
        UpdateDownloadAsync = $null
        UpdateStaged = ''
        UpdateStagedVersion = ''
        UpdateFailures = 0
        UpdateHeadsUpAt = [datetime]::MinValue
        DiskAutoRunning = $false
        LastUiReclaimResultVersion = 0
        ReclaimVerificationTimer = $null
        UiTimer = $null
        StopRequested = $false
        LastCleanup = [datetime]::MinValue
        LastGamePid = 0
        GameWasRunning = $false
        GameSession = $null          # 5.27.5: the running game's session (Core\Games.ps1)
        GameSessionLast = $null
        GameSessionLock = New-Object object   # Q-019: game-sessions.json is written by the controller and deleted by the window
        GameSessionsDeleted = 0
        GamePriorityBlocked = [hashtable]::Synchronized(@{})   # games whose anti-cheat refuses a priority change
        DeviceKind = ''
        # 5.27.5: YUMRAM Guard (Core\Guard.ps1) - written by the controller worker, read by the window.
        GuardKnown = @{}
        GuardCache = [hashtable]::Synchronized(@{})
        GuardAlerts = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        GuardNotices = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        GuardChecked = 0
        GuardHashSet = $null
        GuardHashStamp = ''
        LastGuardTick = [datetime]::MinValue
        CleanCount = 0
        TotalWorkingSetReduced = [int64]0
        TotalAvailableImprovement = [double]0
        Snapshot = $null
        SnapshotVersion = 0
        GraphMemory = New-Object System.Collections.Generic.List[double]
        GraphMemoryAvailable = New-Object System.Collections.Generic.List[double]
        GraphCPU = New-Object System.Collections.Generic.List[double]
        GraphGPU = New-Object System.Collections.Generic.List[double]
        GraphPointsLimit = 60
        SyncRoot = New-Object object
        SuppressUiEvents = $false
        LastGpuSample = [datetime]::MinValue
        LastGameSample = [datetime]::MinValue
        CleanupRunning = $false
        CleanupCandidateSnapshot = @()
        CleanupCandidateSnapshotKey = ''
        CleanupCandidateSnapshotUtc = [datetime]::MinValue
        SingleInstanceMutex = $null
        SingleInstanceOwned = $false
        ShowSignal = $null
        ExitRequested = $false
        CloseHintShown = $false
        StoppedOptionalServices = New-Object System.Collections.Generic.List[string]
        CacheLock = New-Object object
        LogLock = New-Object object
        CleanupLock = New-Object object
        RequestLock = New-Object object
        CleanupRequested = $false
        CleanupForceRequested = $false
        CleanupSafeOnlyRequested = $false
        CleanupOneShotController = $false
        CleanupResult = $null
        CleanupResultVersion = 0
        LastControllerClean = [datetime]::MinValue
        LastMemoryAreaAssist = [datetime]::MinValue
        LastTelemetryUpdate = [datetime]::MinValue
        LastCoreTelemetryUpdate = [datetime]::MinValue
        LastTelemetryCycle = [datetime]::MinValue
        TelemetryErrorCount = 0
        TelemetrySuccessCount = 0
        ReclaimLock = New-Object object
        ReclaimRunning = $false
        LastReclaim = $null
        ReclaimResult = $null
        ReclaimResultVersion = 0
        ReclaimHistory = New-Object System.Collections.Generic.Queue[object]
        ReclaimLearning = @{}
        ReclaimLearningLoaded = $false
        ResearchState = [pscustomobject]@{Phase='Idle';Stage='Idle';Index=0;Total=0;Key='';Name='';Message='';Confidence=0;Completed=$true;Updated=Get-Date;Error=''}
        LastAutoStandbyPurge = [datetime]::MinValue
        ScanResult = $null
        ScanResultVersion = 0
        CpuCounter = $null
        BrushCache = @{}
        GPUColor = '#B7E3FF'
        GraphInitialized = $false
        GraphMemoryLine = $null
        GraphMemoryAvailableLine = $null
        GraphCPULine = $null
        GraphGPULine = $null
        LastUiCleanupResultVersion = 0
        LastUiSnapshotVersion = 0
        ProcessCleanupTimes = @{}
        ProcessCpuMapCache = @{}
        ProcessCpuMapTimestamp = [datetime]::MinValue
        TelemetryCache = [System.Collections.Hashtable]::Synchronized(@{ Snapshot = $null; SnapshotVersion = 0; LastCore = [datetime]::MinValue; LastGpu = [datetime]::MinValue; LastGame = [datetime]::MinValue; CoreCount = 0; AuxCount = 0; ErrorCount = 0; LastError = '' })
        ScanRunspace = $null
        ScanPowerShell = $null
        ScanAsync = $null
        TelemetryCoreRunspace = $null
        TelemetryCorePowerShell = $null
        TelemetryCoreAsync = $null
        TelemetryAuxRunspace = $null
        TelemetryAuxPowerShell = $null
        TelemetryAuxAsync = $null
        TelemetryStopEvent = $null
        # 5.15 review: every key a background thread writes exists from the start. $script:Yum is an ordered
        # dictionary shared by the UI thread and 4 runspaces; adding a NEW key changes its internal structure,
        # which is not safe while another thread reads it. Updating an existing key's value is a simple swap.
        CpuBalance = $null
        CpuBalanceAsync = $null
        CpuBalancePowerShell = $null
        CpuBalanceRunspace = $null
        CpuBalanceStop = $null
        CpuProfile = $null
        CpuCimInfo = $null
        CpuCimQuery = $null
        IntelligencePreload = $null
        ProcessMetaCache = $null
        ProcessMetaWarmup = $null
        CpuKnowledge = $null
        CpuBenchPid = 0
        CpuBenchStart = [int64]0
        CpuCareForegroundOverride = 0
        CpuCareGameOverride = 0
        CommunityKnowledge = $null
        CommunityPromptPending = $false
        CommunityGamesPending = $false
        CommunityGamesNextTry = [datetime]::MinValue
        CommunityFetchPs = $null
        CommunityFetchAsync = $null
        LastMemoryCombine = $null
    }
}

function Get-YumDefaultConfigPath {
    Join-Path $script:Root 'Config\default-config.json'
}

function ConvertTo-YumHashtable {
    param($Object)
    if ($Object -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $Object.PSObject.Properties) { $h[$p.Name] = ConvertTo-YumHashtable $p.Value }
        return $h
    }
    if ($Object -is [System.Collections.IEnumerable] -and -not ($Object -is [string])) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $Object) { [void]$list.Add((ConvertTo-YumHashtable $item)) }
        # 5.16.1: the comma keeps the list a list (PowerShell otherwise turns [] into nothing and a one-item list into
        # a bare value - that is how a name list could end up saved as {} and shown as a .NET type name).
        return ,$list.ToArray()
    }
    return $Object
}

function New-YumConfigFromDefaults {
    $defaultPath = Get-YumDefaultConfigPath
    if (-not (Test-Path -LiteralPath $defaultPath)) { throw "Default configuration not found: $defaultPath" }
    $json = Get-Content -LiteralPath $defaultPath -Raw | ConvertFrom-Json
    ConvertTo-YumHashtable $json
}

function Merge-YumHashtable {
    # 5.3.1: was [hashtable]. The config is an [ordered] dictionary, and binding it to a [hashtable]
    # parameter makes PowerShell pass a *converted copy*, so every saved user setting was merged into
    # a throwaway object and the app started on defaults at every launch (e.g. target back to 4 GB).
    param([System.Collections.IDictionary]$Base,[System.Collections.IDictionary]$Override)
    foreach ($key in @($Override.Keys)) {
        if ($Base.Contains($key) -and $Base[$key] -is [System.Collections.IDictionary] -and $Override[$key] -is [System.Collections.IDictionary]) {
            Merge-YumHashtable -Base $Base[$key] -Override $Override[$key]
        } else { $Base[$key] = $Override[$key] }
    }
}

function Start-YumRecycleBatch {
    # 5.29.3 (Q-051): one removal of several items. Windows keeps a Recycle Bin only up to its size and then deletes the oldest
    # things in it for good - with many items at once that is what was moved a moment ago. From here on Get-YumRecycleBinRoom
    # counts what this removal already moved, per drive, and says no when the next item would not fit together with it.
    $script:YumRecycleBatch=@{}
}

function Get-YumRecycleBinNote {
    # What to tell the person before several items go to the Recycle Bin: '' when they fit next to what is in it. -Items: Path, Size.
    param([object[]]$Items)
    $sum=@{}
    foreach($i in @($Items | Where-Object { $null -ne $_ })){ $r=''; try{ $r=[IO.Path]::GetPathRoot([IO.Path]::GetFullPath([string]$i.Path)) }catch{}; if($r){ $sum[$r]=[double]$(if($sum.ContainsKey($r)){$sum[$r]}else{0})+[double]$i.Size } }
    $out=@()
    foreach($r in @($sum.Keys | Sort-Object)){
        $room=Get-YumRecycleBinRoom -Path $r -Bytes 0
        if(-not $room.Fits -or [double]$room.CapBytes -le 0){ continue }   # no Recycle Bin here: each item is left alone and says so
        $cap=[double]$room.CapBytes; $d=$r.TrimEnd('\')
        if($sum[$r] -gt $cap*0.95){ $out+=('The Recycle Bin of {0} holds {1}, so YUMRAM moves only as much as fits and leaves the rest where it is.' -f $d,(Format-YumBytes $cap)) }
        $used=Get-YumRecycleBinUsed -Path $r
        if($used -gt 0 -and ($used+[Math]::Min($sum[$r],$cap)) -gt $cap*0.95){ $out+=('The Recycle Bin of {0} already has {1} in it. To make room, Windows deletes the oldest things in it for good. If you may still need something from there, press Cancel and look first.' -f $d,(Format-YumBytes $used)) }
    }
    return ($out -join "`r`n`r`n")
}

function Get-YumRecycleBinUsed {
    # How much of yours is in the Recycle Bin of this path's drive, from Windows' own records. 0 when unknown.
    param([string]$Path)
    try{ Initialize-YumRecycleType; return [double][YumRecycle]::Used($Path) }catch{ return 0.0 }
}

function Get-YumRecycleBinRoom {
    # 5.28.5: can Path (Bytes, or measured) really go to the Recycle Bin? Windows deletes for good - silently, with the
    # "only error dialogs" option YUMRAM uses - what is too big for the bin, or on a drive without one, or when the bin
    # is set to "don't move files to the Recycle Bin". Callers then refuse instead of calling that "moved to the
    # Recycle Bin". Here (Config.ps1) because every background job loads this file. Returns @{Fits;Why;Bytes;CapBytes}.
    param([string]$Path,[long]$Bytes=-1)
    try{
        $full=[IO.Path]::GetFullPath($Path); $root=[IO.Path]::GetPathRoot($full)
        if(-not $root -or $root.StartsWith('\\')){ return [pscustomobject]@{Fits=$false;Why='it is on a network drive, which has no Recycle Bin'} }
        $drive=New-Object IO.DriveInfo($root)
        if($drive.DriveType -ne [IO.DriveType]::Fixed){ return [pscustomobject]@{Fits=$false;Why='this drive has no Recycle Bin'} }
        if($null -eq (Get-Variable -Name YumRecycleBinCache -Scope Script -ValueOnly -ErrorAction SilentlyContinue)){ $script:YumRecycleBinCache=@{} }
        $letter=$root.Substring(0,2).ToUpperInvariant()
        if(-not $script:YumRecycleBinCache.ContainsKey($letter)){
            $nuke=$false; $capMB=-1.0
            try{
                $vol=Get-CimInstance Win32_Volume -Filter ("DriveLetter='{0}'" -f $letter) -ErrorAction Stop | Select-Object -First 1
                $guid=[regex]::Match([string]$vol.DeviceID,'\{[0-9A-Fa-f-]+\}').Value
                if($guid){
                    $k=Get-ItemProperty -LiteralPath ('HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\'+$guid) -ErrorAction Stop
                    if($k.PSObject.Properties['NukeOnDelete'] -and [int]$k.NukeOnDelete -eq 1){ $nuke=$true }
                    if($k.PSObject.Properties['MaxCapacity']){ $capMB=[double]$k.MaxCapacity }
                }
            }catch{}
            if($capMB -le 0){ $capMB=[double]$drive.TotalSize*0.05/1MB }   # Windows' default size: about 5% of the drive
            $script:YumRecycleBinCache[$letter]=[pscustomobject]@{Nuke=$nuke;CapBytes=[double]$capMB*1MB}
        }
        $bin=$script:YumRecycleBinCache[$letter]
        if($bin.Nuke){ return [pscustomobject]@{Fits=$false;Why='the Recycle Bin is turned off for this drive'} }
        if($Bytes -lt 0){
            # Measure, stopping as soon as it is clearly too big.
            $Bytes=0L
            if([IO.File]::Exists($full)){ $Bytes=(New-Object IO.FileInfo($full)).Length }
            else{
                $stack=New-Object Collections.Generic.Stack[string]; $stack.Push($full)
                while($stack.Count -and $Bytes -le $bin.CapBytes){
                    $d=$stack.Pop()
                    try{ foreach($f in (New-Object IO.DirectoryInfo($d)).GetFiles()){ $Bytes+=$f.Length } }catch{}
                    try{ foreach($s in (New-Object IO.DirectoryInfo($d)).GetDirectories()){ if(-not ($s.Attributes -band [IO.FileAttributes]::ReparsePoint)){ $stack.Push($s.FullName) } } }catch{}
                }
            }
        }
        if([double]$Bytes -gt $bin.CapBytes){ return [pscustomobject]@{Fits=$false;Why=('it is too big for the Recycle Bin ({0:N1} GB)' -f ($Bytes/1GB));Bytes=[double]$Bytes;CapBytes=[double]$bin.CapBytes} }
        # 5.29.3 (Q-051): together with what this removal already moved (5 % kept free for how Windows rounds sizes up).
        $batch=Get-Variable -Name YumRecycleBatch -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        if($null -ne $batch -and $batch.ContainsKey($letter) -and ([double]$batch[$letter]+[double]$Bytes) -gt $bin.CapBytes*0.95){ return [pscustomobject]@{Fits=$false;Why='the Recycle Bin is full with what was just moved';Bytes=[double]$Bytes;CapBytes=[double]$bin.CapBytes} }
        return [pscustomobject]@{Fits=$true;Why='';Bytes=[double]$Bytes;CapBytes=[double]$bin.CapBytes}
    }catch{
        return [pscustomobject]@{Fits=$true;Why='';Bytes=0.0;CapBytes=0.0}   # could not tell: same as before 5.28.5
    }
}

function Initialize-YumRecycleType {
    # 5.28.7 (user screenshot: Windows' "Folder Access Denied - Try Again / Cancel" box over Leftovers): the Recycle Bin
    # move .NET offers (VisualBasic FileSystem, "OnlyErrorDialogs") still shows Windows' own error boxes - and the
    # background job waits on them until someone clicks. This is the same Windows call (SHFileOperation) with every
    # box switched off; YUMRAM says what happened itself. As administrator, Unlock gives Administrators access where a
    # removed program locked its leftovers (security programs often do), the same way the Windows.old cleaner does:
    # only where access is refused, never following a link (junction) out of the folder.
    if('YumRecycle' -as [type]){ return }
    Add-YumCompiledType -TypeName 'YumRecycle' -Source @'
using System; using System.IO; using System.Collections.Generic; using System.Runtime.InteropServices;
using System.Security.AccessControl; using System.Security.Principal;
public static class YumRecycle {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEOPSTRUCT { public IntPtr hwnd; public uint wFunc; public string pFrom; public string pTo; public ushort fFlags; public bool fAnyOperationsAborted; public IntPtr hNameMappings; public string lpszProgressTitle; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern int SHFileOperationW(ref SHFILEOPSTRUCT op);
    [DllImport("ntdll.dll")] static extern int RtlAdjustPrivilege(int privilege, bool enable, bool currentThread, out bool wasEnabled);
    const uint FO_DELETE = 3;
    // FOF_SILENT | FOF_NOCONFIRMATION | FOF_ALLOWUNDO | FOF_NOERRORUI: to the Recycle Bin, no box of any kind.
    const ushort Flags = 0x0004 | 0x0010 | 0x0040 | 0x0400;
    public static int Send(string path) {
        var op = new SHFILEOPSTRUCT(); op.wFunc = FO_DELETE; op.pFrom = Path.GetFullPath(path) + "\0\0"; op.fFlags = Flags;
        int r = SHFileOperationW(ref op);
        if (r == 0 && op.fAnyOperationsAborted) r = 1223;   // ERROR_CANCELLED
        return r;
    }
    static readonly SecurityIdentifier Admins = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
    static bool privileges;
    static void EnablePrivileges() { if (privileges) return; bool w; RtlAdjustPrivilege(9, true, false, out w); RtlAdjustPrivilege(17, true, false, out w); RtlAdjustPrivilege(18, true, false, out w); privileges = true; }
    static bool Open(FileSystemInfo item) {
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
            return true;
        } catch { return false; }
    }
    static bool Denied(FileSystemInfo item) {
        try { var d = item as DirectoryInfo; if (d != null) d.GetFileSystemInfos(); else using (File.Open(item.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) { } return false; }
        catch (UnauthorizedAccessException) { return true; } catch { return false; }
    }
    // GitHub #46: where Windows keeps what it moved to the Recycle Bin - a "$I" record per item (its original path),
    // in <drive>\$Recycle.Bin\<your account's SID>. Used to confirm an item really went there.
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern uint QueryDosDeviceW(string device, System.Text.StringBuilder target, int max);
    public static bool IsSubst(string path) {
        try { string root = Path.GetPathRoot(Path.GetFullPath(path)); if (root == null || root.Length < 2 || root[1] != ':') return false;
              var sb = new System.Text.StringBuilder(1024); if (QueryDosDeviceW(root.Substring(0, 2), sb, sb.Capacity) == 0) return false;
              return sb.ToString().StartsWith(@"\??\"); } catch { return false; }
    }
    // 5.29.3 (Q-051): the sizes in the records of what is in your Recycle Bin on that drive.
    public static long Used(string anyPathOnDrive) {
        long sum = 0;
        var d = new DirectoryInfo(BinDir(Path.GetPathRoot(Path.GetFullPath(anyPathOnDrive)))); if (!d.Exists) return 0;
        foreach (var f in d.GetFiles("$I*")) {
            try { using (var s = f.Open(FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) { var b = new byte[16]; if (s.Read(b, 0, 16) == 16) { long n = BitConverter.ToInt64(b, 8); if (n > 0) sum += n; } } } catch { }
        }
        return sum;
    }
    static string BinDir(string root) { return Path.Combine(root, "$Recycle.Bin", WindowsIdentity.GetCurrent().User.Value); }
    public static string OriginalPath(string iFile) {
        try {
            byte[] b = File.ReadAllBytes(iFile); if (b.Length < 28) return "";
            long ver = BitConverter.ToInt64(b, 0);
            if (ver == 2) { int n = BitConverter.ToInt32(b, 24); int len = Math.Min(Math.Max(n, 0) * 2, b.Length - 28); return System.Text.Encoding.Unicode.GetString(b, 28, len).TrimEnd('\0'); }
            if (ver == 1) { int len = Math.Min(520, b.Length - 24); return System.Text.Encoding.Unicode.GetString(b, 24, len).Split('\0')[0]; }
        } catch { }
        return "";
    }
    // Every record on that drive since a time: { $I file, original path }.
    public static List<string[]> Entries(string anyPathOnDrive, DateTime sinceUtc) {
        var list = new List<string[]>();
        try {
            var d = new DirectoryInfo(BinDir(Path.GetPathRoot(Path.GetFullPath(anyPathOnDrive)))); if (!d.Exists) return list;
            foreach (var f in d.GetFiles("$I*")) { if (f.CreationTimeUtc < sinceUtc && f.LastWriteTimeUtc < sinceUtc) continue; list.Add(new[] { f.FullName, OriginalPath(f.FullName) }); }
        } catch { }
        return list;
    }
    public static bool InBin(string fullPath, DateTime sinceUtc) {
        string want = Path.GetFullPath(fullPath).TrimEnd('\\');
        foreach (var e in Entries(fullPath, sinceUtc)) if (string.Equals(e[1].TrimEnd('\\'), want, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }
    // Tests only: empties from the Recycle Bin the item that came from exactly this path, or from under it (a test's own
    // uniquely named temp folder or file) - nothing else.
    public static int PurgeFrom(string folder) {
        int n = 0; string exact = Path.GetFullPath(folder).TrimEnd('\\'), pre = exact + "\\";
        foreach (var e in Entries(folder, DateTime.MinValue)) {
            string o = e[1].TrimEnd('\\'); if (!string.Equals(o, exact, StringComparison.OrdinalIgnoreCase) && !o.StartsWith(pre, StringComparison.OrdinalIgnoreCase)) continue;
            string r = Path.Combine(Path.GetDirectoryName(e[0]), "$R" + Path.GetFileName(e[0]).Substring(2));
            try { if (Directory.Exists(r)) Directory.Delete(r, true); else if (File.Exists(r)) File.Delete(r); File.Delete(e[0]); n++; } catch { }
        }
        return n;
    }
    // Returns how many locked files and folders were opened up for Administrators (needs administrator).
    public static int Unlock(string root) {
        int opened = 0, seen = 0;
        if (string.IsNullOrEmpty(root)) return 0;
        FileSystemInfo top = Directory.Exists(root) ? (FileSystemInfo)new DirectoryInfo(root) : new FileInfo(root);
        if (!top.Exists || (top.Attributes & FileAttributes.ReparsePoint) != 0) return 0;
        if (Denied(top) && Open(top)) opened++;
        var d0 = top as DirectoryInfo; if (d0 == null) return opened;
        var stack = new Stack<DirectoryInfo>(); stack.Push(d0);
        while (stack.Count > 0 && seen < 20000) {
            var d = stack.Pop(); FileSystemInfo[] items;
            try { items = d.GetFileSystemInfos(); }
            catch (UnauthorizedAccessException) { if (!Open(d)) continue; opened++; try { items = d.GetFileSystemInfos(); } catch { continue; } }
            catch { continue; }
            foreach (var it in items) {
                seen++;
                if ((it.Attributes & FileAttributes.ReparsePoint) != 0) continue;   // a link: never followed
                if (Denied(it) && Open(it)) opened++;
                var sub = it as DirectoryInfo; if (sub != null) stack.Push(sub);
            }
        }
        return opened;
    }
}
'@
}

function Move-YumToRecycleBin {
    # 5.28.7: moves a file or folder to the Recycle Bin with no Windows box; throws a plain sentence when it could not.
    # -Unlock (administrator only): a folder a removed program locked is opened for Administrators first, if needed.
    # Returns $true when the item is confirmed in the Recycle Bin, $false when Windows removed it for good anyway (the
    # caller says so). GitHub #46: Windows deletes for good - silently, and still reports success - what cannot go to the Recycle Bin
    # (too big for it, or a drive without one). That is checked first and refused, so "moved" always means it can come
    # back. -Bytes: the size when the caller already knows it.
    param([Parameter(Mandatory=$true)][string]$Path,[switch]$Unlock,[long]$Bytes=-1)
    Initialize-YumRecycleType
    $exists={ [IO.File]::Exists($Path) -or [IO.Directory]::Exists($Path) }
    if(-not (& $exists)){ return $true }   # already gone: nothing of yours was lost here
    $room=Get-YumRecycleBinRoom -Path $Path -Bytes $Bytes
    if(-not $room.Fits){ throw ('left alone: {0}, so removing it could not be undone' -f $room.Why) }
    # GitHub #46 (QA): Windows also deletes for good a path of 260+ characters and anything on a drive letter that
    # points to a folder (subst) - refused the same way.
    $full=''; try{ $full=[IO.Path]::GetFullPath($Path) }catch [IO.PathTooLongException] { $full=('x'*300) }
    if($full.Length -ge 260){ throw 'left alone: its path is too long for the Recycle Bin, so removing it could not be undone' }
    if([YumRecycle]::IsSubst($full)){ throw 'left alone: this drive letter points to a folder (it has no Recycle Bin of its own), so removing it could not be undone' }
    $since=[DateTime]::UtcNow.AddSeconds(-2)
    $admin=$false; try{ $admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }catch{}
    $code=[YumRecycle]::Send($Path)
    if((& $exists) -and $Unlock -and $admin){
        if([YumRecycle]::Unlock($Path) -gt 0){ $code=[YumRecycle]::Send($Path) }
    }
    if(& $exists){
        $why=switch($code){
            { $_ -in 5,0x78 } { $(if($admin){'Windows refused access to part of it'}else{'Windows protects part of it - only YUMRAM running as administrator can remove it'}) }
            # 0x7C (DE_INVALIDFILES): what the Recycle Bin move says when a file is open in a program.
            { $_ -in 32,33,0x7C } { 'a file in it is open in a program - close it and try again' }
            1223 { 'Windows stopped the move' }
            default { 'Windows could not move it to the Recycle Bin' }
        }
        throw $why
    }
    $batch=Get-Variable -Name YumRecycleBatch -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if($null -ne $batch){ $l=$full.Substring(0,2).ToUpperInvariant(); $batch[$l]=[double]$(if($batch.ContainsKey($l)){$batch[$l]}else{0})+[double]$room.Bytes }
    return [bool]([YumRecycle]::InBin($full,$since))
}

function Test-YumTestWritingRealConfig {
    # 5.27.5: a test script (anything under ...\Tests\) must never save into the real YUMRAM folder's config.json.
    # About 30 tests load the real settings, set Logging=$false and then save - that left the user's activity log
    # off for good (there is no Settings switch to turn it back on).
    try {
        $caller = Get-PSCallStack | Where-Object { [string]$_.ScriptName -match '\\Tests\\' } | Select-Object -First 1
        if ($null -eq $caller) { return $false }
        $appRoot = ([string]$caller.ScriptName -replace '\\Tests\\.*$','').TrimEnd('\')
        $dir = [IO.Path]::GetFullPath([string]$script:Yum.ConfigDirectory).TrimEnd('\')
        return ($dir -ieq $appRoot)
    } catch { return $false }
}

function Save-YumConfig {
    try {
        if (Test-YumTestWritingRealConfig) { return $true }
        if (-not (Test-Path -LiteralPath $script:Yum.ConfigDirectory)) {
            New-Item -ItemType Directory -Path $script:Yum.ConfigDirectory -Force | Out-Null
        }
        $json = $script:Yum.Config | ConvertTo-Json -Depth 8
        $tmp = "$($script:Yum.ConfigFile).tmp"
        Set-Content -LiteralPath $tmp -Value $json -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $script:Yum.ConfigFile -Force
        return $true
    } catch {
        Write-YumLogException 'Config save failed' $_.Exception
        return $false
    }
}

# 5.16.1 (user: "I may have undervolted my GPU and overclocked my CPU - it won't mess with it?"). YUMRAM never
# changes clocks, voltages, power limits, fan curves or power plans. On top of that, the tools that apply and keep
# those settings are never trimmed (RAM care / Free RAM) and never held back (CPU care) - whatever config says.
# Names are process names without .exe, lower case.
$script:YumTuningToolNames=@(
    'msiafterburner','rtss','rtsshooksloader','rtsshooksloader64','encoderserver','encoderserver64',
    'amd ryzen master','amdryzenmaster','ryzenmaster','throttlestop','xtuservice','xtu3service','perftune','xtucli',
    'gputweak','gputweakii','gputweakiii','precisionx_x64','precision x1','precisionx1','nvidiainspector','nvidiaprofileinspector',
    'radeonsoftware','amdrsserv','amdrssrcext','amdow','nvcontainer','nvidia app','nvidia overlay',
    'armourycrate.service','armourycrate.usersessionhelper','asus_framework','lenovolegiontoolkit','legiontoolkit',
    'omencommandcenterbackground','omencommandcenter','awcc','alienware command center','msi.centralserver','msi_central_service',
    'dragon center','gcc','fancontrol','hwinfo64','hwinfo32','undervolt'
)
function Test-YumTuningTool {
    param([string]$Name)
    if([string]::IsNullOrWhiteSpace($Name)){return $false}
    return ($script:YumTuningToolNames -contains (([string]$Name) -replace '\.exe$','').Trim().ToLowerInvariant())
}

# 5.27.7 (issue #9, SignPath's installer rule): YUMRAM-Setup.exe shows the privacy policy and lets the user switch off,
# before YUMRAM first runs, each feature that contacts a service on its own. Setup writes the choices to
# install-choices.json in the YUMRAM folder; they are applied here once and the file is removed. Only these keys, only
# true/false - the file can never change anything else. 5.28.8 (QA): a run that does not save settings (the command line)
# applies them for itself but keeps the file, so a first run from the command line never loses them.
$script:YumInstallChoiceKeys=@('UpdateCheckEnabled','EnableOnlineResearch')
# 5.28.9 (QA, release blocker): only the command line (App\Cli.ps1) sets this, to $true after Bootstrap. The window
# start runs under Set-StrictMode -Version Latest, where reading an unset variable throws: after an install from the
# setup window (install-choices.json present) YUMRAM 5.28.8 stopped at every start. A normal start saves its settings.
$script:YumConfigNotSaved=$false

function Import-YumInstallChoices {
    $f=Join-Path $script:Yum.ConfigDirectory 'install-choices.json'
    if(-not [IO.File]::Exists($f)){ return }
    try{
        $c=Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        foreach($k in $script:YumInstallChoiceKeys){
            $p=$c.PSObject.Properties[$k]
            if($null -ne $p -and $p.Value -is [bool]){ $script:Yum.Config[$k]=[bool]$p.Value }
        }
        # 5.28.9: the weekly game tips file has no switch of its own any more (it follows the update check). Setup's
        # silent /NoSharedResults still writes CommunityUseShared=false, and that "off" is kept (Test-YumUseSharedResults).
        $p=$c.PSObject.Properties['CommunityUseShared']
        if($null -ne $p -and $p.Value -is [bool] -and -not [bool]$p.Value){ $script:Yum.Config['CommunityUseShared']=$false }
        try{ Write-YumLog ('Setup choices applied: ' + (($script:YumInstallChoiceKeys | ForEach-Object { '{0}={1}' -f $_,$script:Yum.Config[$_] }) -join ', ')) }catch{}
    }catch{ try{ Write-YumLogException 'Setup choices could not be read' $_.Exception }catch{} }
    if([bool]$script:YumConfigNotSaved){ return }
    try{ Remove-Item -LiteralPath $f -Force -ErrorAction Stop }catch{}
}

function Get-YumConfigResetNoticePath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'config-reset-notice.txt') }
function Clear-YumShownConfigResetNotice {
    # 5.28.6 (GitHub #39): the window clears ConfigResetNotice once it has shown it; then the kept notice goes too. Only
    # in the YUMRAM that runs (holds the "already running" lock) - the short first start leaves it for that one.
    try {
        if (-not [bool]$script:Yum.SingleInstanceOwned -or [string]$script:Yum['ConfigResetNotice']) { return }
        $nf = Get-YumConfigResetNoticePath
        if ([IO.File]::Exists($nf)) { [IO.File]::Delete($nf) }
    } catch { }
}

$script:YumThemeNames=@('System','Dark','Light','Bubblegum','BubblegumLight','Lavender','LavenderLight','Midnight','MidnightLight','Ocean','OceanLight','Forest','ForestLight','Sunset','SunsetLight','Crimson','CrimsonLight')

function Resolve-YumThemeName {
    # 5.28.8 (owner: "we only need thebubblg gum dark and light ... i dont ant duplicates"; Docs/Design/THEMES-2026-12.md):
    # look-alike themes were merged. A saved, imported or typed old name gives its closest remaining theme - never the
    # dark design colours an unknown name would get, and never an error.
    # 5.28.9 (owner: "classic purple should be lavender and should have white version do we need oled black"): Classic
    # purple is Lavender (with a light twin again), and OLED black is merged into Dark (already near-black).
    param([string]$Name)
    $retired=@{Pink='Bubblegum';Rose='Bubblegum';PinkLight='BubblegumLight';RoseLight='BubblegumLight';Classic='Lavender'
        ClassicLight='LavenderLight';Oled='Dark';OledLight='Light'}
    if($Name -and $retired.ContainsKey($Name.Trim())){ return $retired[$Name.Trim()] }
    # 5.28.8 (QA, CEO group 6): a name YUMRAM never had ('Nonsense', a typo in config.json, a theme from a newer copy)
    # drew Classic's dark colours with no card ticked in Settings. It becomes System (Follow Windows); the known names
    # keep their own spelling. Empty stays empty (the default applies). UI\Themes.ps1 Get-YumThemeList is the same list
    # (ThemeTest checks they match).
    if([string]::IsNullOrWhiteSpace($Name)){ return $Name }
    $known=@($script:YumThemeNames | Where-Object { $_ -ieq $Name.Trim() })
    if($known.Count){ return [string]$known[0] }
    return 'System'
}

function Initialize-YumConfig {
    $script:Yum = New-YumRamRuntime
    $script:Yum.ConfigFile = Join-Path $script:Yum.ConfigDirectory 'config.json'
    $script:Yum.StateFile = Join-Path $script:Yum.ConfigDirectory 'state.json'

    $defaults = New-YumConfigFromDefaults
    $loaded = $false
    $savedVersion = ''   # 5.29.3 (Q-039): the version that wrote config.json; the defaults always hold this version's number
    $savedGoal = $false; $savedGoalValue = $null; $savedAuto = $false; $savedAutoValue = $null
    if (Test-Path -LiteralPath $script:Yum.ConfigFile) {
        try {
            $current = ConvertTo-YumHashtable ((Get-Content -LiteralPath $script:Yum.ConfigFile -Raw) | ConvertFrom-Json)
            if ($null -eq $current -or -not ($current -is [System.Collections.IDictionary])) { throw 'config.json does not hold settings' }
            if ($current.Contains('Version')) { $savedVersion = [string]$current['Version'] }
            $savedGoal = $current.Contains('MinimumAvailableGB')   # 5.28.9 (G1): before a bad value is dropped below
            if ($savedGoal) { $savedGoalValue = $current['MinimumAvailableGB'] }
            $savedAuto = $current.Contains('MemoryGoalAuto'); if ($savedAuto) { $savedAutoValue = $current['MemoryGoalAuto'] }
            # 5.28.5: a value that should be a number but is not (a hand edit) used to stop YUMRAM starting at all,
            # silently. That one setting goes back to its default instead.
            foreach ($nk in @($current.Keys)) {
                if (-not $defaults.Contains($nk)) { continue }
                $dv = $defaults[$nk]
                if (-not ($dv -is [int] -or $dv -is [long] -or $dv -is [double] -or $dv -is [decimal])) { continue }
                $cv = $current[$nk]
                if ($cv -is [int] -or $cv -is [long] -or $cv -is [double] -or $cv -is [decimal]) { continue }
                $num = 0.0
                if (-not [double]::TryParse([string]$current[$nk], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
                    Write-YumLog ('Config: {0}="{1}" is not a number; its default {2} is used.' -f $nk, [string]$current[$nk], $dv)
                    $current.Remove($nk)
                }
            }
            Merge-YumHashtable -Base $defaults -Override $current
            $loaded = $true
        } catch {
            Write-YumLogException 'Config load failed; defaults used' $_.Exception
            # 5.28.5: the damaged file used to be overwritten with defaults below, losing every setting with no trace.
            # Keep it next to config.json and tell the user once the window is up.
            $kept = ''
            try {
                $kept = Join-Path $script:Yum.ConfigDirectory ('config.damaged-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                Copy-Item -LiteralPath $script:Yum.ConfigFile -Destination $kept -Force -ErrorAction Stop
            } catch { $kept = '' }
            $script:Yum['ConfigResetNotice'] = if ($kept) { 'Your settings file was damaged, so YUMRAM started with its normal settings. The old file was kept as {0}.' -f [IO.Path]::GetFileName($kept) } else { 'Your settings file was damaged, so YUMRAM started with its normal settings.' }
            # 5.28.6 (GitHub #39): the first start (not administrator) finds the damage and then starts YUMRAM again as
            # administrator - the notice lived only in its memory and was never shown. It is kept in a small file until
            # the window has shown it (Clear-YumShownConfigResetNotice).
            try { if (-not (Test-YumTestWritingRealConfig)) { [IO.File]::WriteAllText((Get-YumConfigResetNoticePath), [string]$script:Yum['ConfigResetNotice'], (New-Object Text.UTF8Encoding $false)) } } catch { }
        }
    }
    # 5.28.6 (GitHub #39): a notice an earlier start of YUMRAM kept for this one.
    if (-not [string]$script:Yum['ConfigResetNotice']) {
        try { $nf = Get-YumConfigResetNoticePath; if ([IO.File]::Exists($nf)) { $t = ([IO.File]::ReadAllText($nf)).Trim(); if ($t) { $script:Yum['StartNote'] = $t
                # 5.29.3 (D-065): the updater's "didn't finish" is for versions before 5.29.3. This one says it itself, with both versions (Invoke-YumUnfinishedUpdateWatch).
                $own = $t.StartsWith("The last update didn't finish.") -and [IO.File]::Exists((Join-Path ([string]$script:Yum.ConfigDirectory) 'update-attempts.json'))
                if (-not $own) { $script:Yum['ConfigResetNotice'] = $(if ($t.Length -gt 400) { $t.Substring(0, 400) } else { $t }) } } } } catch { }
    }
    $script:Yum.Config = $defaults
    # 5.16.1 repair: name lists must hold names. A list once saved as {} was shown in Settings as
    # 'system.collections.specialized.ordereddictionary' and saved back as an entry. Objects and such type names are dropped.
    foreach($lk in 'CpuBalanceExclusions','ProtectedProcesses','KnownGames','OptionalBackgroundProcesses','NotGames'){
        if(-not $script:Yum.Config.Contains($lk)){continue}
        $lv=$script:Yum.Config[$lk]
        $bad=($lv -is [System.Collections.IDictionary]) -or (@(@($lv) | Where-Object { -not ($_ -is [string]) -or [string]$_ -match '^(?i)system\.(collections|management)\.' }).Count -gt 0)
        if($bad){ $script:Yum.Config[$lk]=[string[]]@(@($lv) | Where-Object { $_ -is [string] -and $_.Trim() -and $_ -notmatch '^(?i)system\.(collections|management)\.' }) }
    }
    # Release migration: keep one canonical RAM target and one version source.
    if($script:Yum.Config.Contains('SmartScanRefreshSeconds')){$legacyRefresh=[double]$script:Yum.Config.SmartScanRefreshSeconds;if($script:Yum.Config.Contains('IntelligenceRefreshSeconds') -and [double]$script:Yum.Config.IntelligenceRefreshSeconds -eq 20.0){$script:Yum.Config.IntelligenceRefreshSeconds=$legacyRefresh};$script:Yum.Config.Remove('SmartScanRefreshSeconds')}
    # 20 seconds was the historical Intelligence default. Migrate only that old default so custom user values remain untouched.
    if($script:Yum.Config.Contains('IntelligenceRefreshSeconds') -and [double]$script:Yum.Config.IntelligenceRefreshSeconds -eq 20.0){$script:Yum.Config.IntelligenceRefreshSeconds=60.0}
    if(-not $script:Yum.Config.Contains('ResearchConcurrency')){$script:Yum.Config.ResearchConcurrency=1}
    if(-not $script:Yum.Config.Contains('ResearchInterItemDelayMs')){$script:Yum.Config.ResearchInterItemDelayMs=125}
    if(-not $script:Yum.Config.Contains('AutoResearchAfterScan')){$script:Yum.Config.AutoResearchAfterScan=$false}

    if(-not $script:Yum.Config.Contains('ServiceScanMaxItems')){$script:Yum.Config.ServiceScanMaxItems=300}
    if(-not $script:Yum.Config.Contains('AppScanMaxItems')){$script:Yum.Config.AppScanMaxItems=250}
    if(-not $script:Yum.Config.Contains('TargetMaintenanceEnabled')){$script:Yum.Config.TargetMaintenanceEnabled=$true}
    if(-not $script:Yum.Config.Contains('TargetMaintenanceHysteresisGB')){$script:Yum.Config.TargetMaintenanceHysteresisGB=0.3}
    if(-not $script:Yum.Config.Contains('TargetMaintenanceMinimumIntervalSeconds')){$script:Yum.Config.TargetMaintenanceMinimumIntervalSeconds=15}
    if(-not $script:Yum.Config.Contains('IntelligentServiceCleanupEnabled')){$script:Yum.Config.IntelligentServiceCleanupEnabled=$false}
    if(-not $script:Yum.Config.Contains('AutoCloseOptionalApps')){$script:Yum.Config.AutoCloseOptionalApps=$false}   # 5.15 audit F2
    if(-not $script:Yum.Config.Contains('IntelligentServiceStopThresholdGB')){$script:Yum.Config.IntelligentServiceStopThresholdGB=0.75}
    if(-not $script:Yum.Config.Contains('IntelligentServiceMaxStopsPerSession')){$script:Yum.Config.IntelligentServiceMaxStopsPerSession=2}
    if(-not $script:Yum.Config.Contains('AutoRestoreSessionStoppedServices')){$script:Yum.Config.AutoRestoreSessionStoppedServices=$true}
    # 5.3.1 migration: raise values that are still at the old (too timid) defaults. Anything the
    # user changed away from the old default is left alone.
    # Each entry: @(new value, old default, older default...). 5.4 raised the per-pass defaults again.
    # 5.29.3 (Q-039): only for settings written by a version before 5.16, the first with all of these values. It ran at every
    # start, so someone who picked 30 seconds between cleanups, or 3 programs per round, got 15 and 10 back the next time.
    $oldDefaults=@{AutoMemoryAreaAssistSeconds=@(600,45);SafeProcessesPerPass=@(6,2,3);BalancedProcessesPerPass=@(10,3,5);AggressiveProcessesPerPass=@(16,5,8);MinimumCleanIntervalSeconds=@(15,30);ReclaimMaxProcessActions=@(8,3);GPUIntervalSeconds=@(5.0,3.0);ResearchInterItemDelayMs=@(50,250)}
    $fromOld=$loaded; try{ if($savedVersion -and [version]($savedVersion -replace '-r\d+$','') -ge [version]'5.16'){ $fromOld=$false } }catch{}
    foreach($k in @($oldDefaults.Keys | Where-Object { $fromOld })){
        try{
            if(-not $script:Yum.Config.Contains($k)){continue}
            $entry=@($oldDefaults[$k]);$current=[double]$script:Yum.Config[$k]
            foreach($old in @($entry[1..($entry.Count-1)])){ if($current -eq [double]$old){ $script:Yum.Config[$k]=$entry[0]; break } }
        }catch{}
    }
    # 5.27.5 repair, once: tests used to save Logging=false into the real config.json, and Settings has no switch for
    # it, so the activity log stayed off. Turn it back on one time; a later hand edit to false is respected.
    if(-not $script:Yum.Config.Contains('LoggingRepaired5275')){ $script:Yum.Config.Logging=$true; $script:Yum.Config.LoggingRepaired5275=$true }
    # 5.28.8: a saved theme that was merged away quietly becomes its closest match (Resolve-YumThemeName).
    if($script:Yum.Config.Contains('Theme')){ $tn=[string]$script:Yum.Config['Theme']; $tr=Resolve-YumThemeName $tn; if($tr -ne $tn){ $script:Yum.Config['Theme']=$tr } }
    # 5.28.7, once: YUMRAM's own results server became the default address. Saved settings still hold the old empty
    # default, so take the new one. Sharing itself stays off unless the user turns it on; a later hand edit is respected.
    # An old "always share" meant "open a GitHub page I still submit myself", not "send quietly": ask again with the new text.
    if(-not $script:Yum.Config.Contains('CommunityEndpoint5287')){
        $script:Yum.Config['CommunityShareEnabled']=$false; $script:Yum.Config['CommunityAsked']=$false   # read once by Convert-YumShareSwitches
        try{ if([string]::IsNullOrWhiteSpace([string]$script:Yum.Config['CommunityEndpoint'])){ $dv=[string]((Get-Content -LiteralPath (Get-YumDefaultConfigPath) -Raw | ConvertFrom-Json).CommunityEndpoint); if($dv -match '^https://'){ $script:Yum.Config.CommunityEndpoint=$dv } } }catch{}
        $script:Yum.Config.CommunityEndpoint5287=$true
    }
    # 5.28.8 (CEO), once: big games that are not in a game library folder or are often missed join a saved KnownGames list.
    # Only names it lacks are added; a name removed by hand later stays removed.
    if(-not $script:Yum.Config.Contains('KnownGames5288')){
        $kg=New-Object System.Collections.Generic.List[string]; foreach($g in @($script:Yum.Config['KnownGames'])){ if($g -is [string] -and $g.Trim()){ $kg.Add($g) } }
        foreach($g in @('cod','GenshinImpact','YuanShen','StarRail','ZenlessZoneZero','League of Legends','dota2','Marvel-Win64-Shipping','RustClient','PathOfExile','PathOfExileSteam','PathOfExile_x64','PathOfExile_x64Steam','FC25','FC26','RDR2','GTA5_Enhanced')){ if(-not (Test-YumNameInList -Name $g -List $kg.ToArray())){ $kg.Add($g) } }
        $script:Yum.Config['KnownGames']=[string[]]$kg.ToArray(); $script:Yum.Config['KnownGames5288']=$true
    }
    # 5.28.8 (CEO), once: looking up unknown programs online became opt-in - off unless you turn it on. Setup ticked it for
    # everyone, so a saved "on" was not a real choice: it goes off one time; turning it on again in Settings is kept.
    if(-not $script:Yum.Config.Contains('OnlineLookupsOptIn5288')){ $script:Yum.Config.EnableOnlineResearch=$false; $script:Yum.Config.OnlineLookupsOptIn5288=$true }
    # 5.28.9 (owner, CEO), once: the two game-sharing switches became one (Convert-YumShareSwitches).
    Convert-YumShareSwitches -Config $script:Yum.Config
    Import-YumInstallChoices
    Set-YumOnlineLookupsCheck -Config $script:Yum.Config -Existing $loaded
    $versionPath=Join-Path $script:Yum.Root 'VERSION'
    $runtimeVersion=''
    if(Test-Path -LiteralPath $versionPath){try{$candidateVersion=(Get-Content -LiteralPath $versionPath -Raw -ErrorAction Stop).Trim();if($candidateVersion -match '^\d+\.\d+\.\d+(-r\d{1,4})?$'){$runtimeVersion=$candidateVersion}}catch{}}
    $script:Yum.Config.Version=$runtimeVersion
    # 5.5: the research engine version follows VERSION, so an upgrade re-checks Unknown results even when
    # config.json still carries the older value.
    # 5.29.0: a test build (5.28.9-r11) shows its full version; the research engine version stays the number alone.
    if(-not [string]::IsNullOrWhiteSpace($runtimeVersion)){$script:Yum.Config.ResearchEngineVersion=($runtimeVersion -replace '-r\d+$','')}
    # 5.3.3: honour the Settings checkbox. It defaults to off (default-config.json), but 5.2.x forced it
    # off here on every launch, so the "Start monitoring automatically" option never worked.
    # 5.28.9 (G1, CEO): the memory goal follows the installed RAM and the mode until the person sets one.
    $script:Yum.Config['MemoryGoalAuto']=Get-YumMemoryGoalAutoOnLoad -HasSavedGoal $savedGoal -SavedGoal $savedGoalValue -HasSavedAuto $savedAuto -SavedAuto $savedAutoValue
    try{ [void](Update-YumAutoMemoryGoal) }catch{}
    $script:Yum.Config.CleanupTargetAvailableGB=[double]$script:Yum.Config.MinimumAvailableGB
    $dbName = if($script:Yum.Config.Contains('IntelligenceDatabaseFileName')){[string]$script:Yum.Config.IntelligenceDatabaseFileName}else{'intelligence-db.json'}
    if ([string]::IsNullOrWhiteSpace($dbName)) { $dbName = 'intelligence-db.json' }
    $script:Yum.IntelligenceDbFile = Join-Path $script:Yum.ConfigDirectory $dbName
    [void](Save-YumConfig)
}

function Set-YumOnlineLookupsCheck {
    # 5.29.3 (Q-038, CEO), once per config: Reset in Settings could turn "Look up unknown programs online" on without a word, so
    # a saved "on" may not be the person's choice. It goes off, and YUMRAM asks once (Request-YumOnlineLookupsAnswer,
    # UI\CommunityDialog.ps1); nothing is looked up before the answer. A new install keeps what was ticked in setup.
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Config,[bool]$Existing)
    if($Config.Contains('OnlineLookupsCheck5293')){ return }
    $Config['OnlineLookupsCheck5293']=$true
    if($Existing -and [bool]$Config['EnableOnlineResearch']){ $Config['EnableOnlineResearch']=$false; $Config['OnlineLookupsAsk']=$true }
}

function Convert-YumShareSwitches {
    # 5.28.9 (owner: one game-sharing switch instead of three; CEO's rules), once per config: "Share my game benchmark
    # results" (CommunityShareEnabled) and "Share how my games run" (CommunityGamesShareEnabled) become ONE switch,
    # "Share my game results" (CommunityShareResults). Never starts sending a kind the person did not agree to:
    #   both on            -> on (they agreed to both);
    #   both off           -> off; not asked again if they ever answered either question, else asked once as usual;
    #   exactly one on     -> OFF, and asked once more with the new text (both kinds) at the next natural point.
    # Turning off drops what was not sent yet: games played before now are never sent (CommunityShareFrom), so a yes
    # later sends only what the question shows. The old keys are removed.
    # "Use game results shared by other people" (CommunityUseShared) no longer has a switch: the weekly download of the
    # public game tips file follows the update check (Test-YumUseSharedResults). A saved "off" is kept; a saved "on"
    # (the old default) is removed, so it follows the update check from now on.
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Config,[datetime]$Now=[datetime]::UtcNow)
    if($Config.Contains('CommunityOneSwitch5289')){ return }
    $flag={ param($n) try{ return ($Config.Contains($n) -and [bool]$Config[$n]) }catch{ return $false } }
    $bench=& $flag 'CommunityShareEnabled'; $games=& $flag 'CommunityGamesShareEnabled'
    $answered=(& $flag 'CommunityAsked') -or (& $flag 'CommunityGamesAsked')
    $hadNew=$Config.Contains('CommunityShareResults') -and [bool]$Config['CommunityShareResults']
    if($bench -and $games){ $Config['CommunityShareResults']=$true; $Config['CommunityShareAsked']=$true }
    elseif($bench -or $games){
        $Config['CommunityShareResults']=$false; $Config['CommunityShareAsked']=$false
        $Config['CommunityShareFrom']=$Now.ToString('o')
    }
    elseif(-not $hadNew){
        $Config['CommunityShareResults']=$false
        $Config['CommunityShareAsked']=($answered -or ($Config.Contains('CommunityShareAsked') -and [bool]$Config['CommunityShareAsked']))
    }
    # "Last shared" (Settings) from the old record of the last game send.
    try{ $ls=[string]$Config['CommunityGamesLastSent']; if($ls -and -not [string]$Config['CommunityLastSharedAt']){ $Config['CommunityLastSharedAt']=$ls; $Config['CommunityLastSharedWhat']='games' } }catch{}
    foreach($old in 'CommunityShareEnabled','CommunityGamesShareEnabled','CommunityAsked','CommunityGamesAsked','CommunityGamesLastSent'){ if($Config.Contains($old)){ $Config.Remove($old) } }
    try{ if($Config.Contains('CommunityUseShared') -and [bool]$Config['CommunityUseShared']){ $Config.Remove('CommunityUseShared') } }catch{}
    $Config['CommunityOneSwitch5289']=$true
}

function Test-YumUseSharedResults {
    # 5.28.9 (CEO): the weekly download of the public game tips file (Community/cpu-community.json; nothing about the
    # person is sent) follows "Check GitHub for a new YUMRAM". Someone who turned "Use game results shared by other
    # people" off before 5.28.9 (or setup's /NoSharedResults) keeps it off. YUMRAM's own measurements always win.
    param($Config=$script:Yum.Config)
    $v={ param($n) try{ if($null -ne $Config -and $Config.Contains($n) -and $null -ne $Config[$n]){ return [bool]$Config[$n] } }catch{}; return $true }
    return ((& $v 'UpdateCheckEnabled') -and (& $v 'CommunityUseShared'))
}

function Enable-YumSharedResults {
    # 5.28.9 (QA): the old "off" for the game tips file has no switch of its own any more, so it must not stay forever.
    # "Turn on" next to "Game tips file: off (you turned it off before)." in Settings (General › Updates and Privacy
    # and data) removes it; About's button leads there.
    # Returns $true when there was an "off" to remove.
    param($Config=$script:Yum.Config)
    try{ if($null -ne $Config -and $Config.Contains('CommunityUseShared')){ $Config.Remove('CommunityUseShared'); return $true } }catch{}
    return $false
}

# 5.28.9 (G1, CEO): every memory goal YUMRAM ever shipped as its default (Config\default-config.json and Settings' "Reset"
# from 5.2.x through 5.28.8). A saved goal still exactly at one of them was most likely never chosen.
$script:YumShippedDefaultGoalsGB=@(4.0)

function Get-YumMemoryGoalAutoOnLoad {
    # 5.28.9 (G1, CEO): is the memory goal automatic after loading config.json?
    # - The marker is saved: automatic ONLY for a real JSON true. Strings ("true"/"false"), numbers (0/1) and null are
    #   the person's goal (manual).
    # - No marker yet (first run, or an update from 5.28.8 and older), once - the marker is saved right after: automatic
    #   when no goal was saved, or the saved goal is a number EXACTLY equal to a goal YUMRAM shipped as its default (4 and
    #   4.0 are the same). Any other value - 10, 4.5, a hand-typed "4", a broken value - stays the person's.
    param([bool]$HasSavedGoal,$SavedGoal,[bool]$HasSavedAuto,$SavedAuto)
    if($HasSavedAuto){ return ($SavedAuto -is [bool] -and $SavedAuto) }
    if(-not $HasSavedGoal){ return $true }
    if(-not ($SavedGoal -is [int] -or $SavedGoal -is [long] -or $SavedGoal -is [double] -or $SavedGoal -is [decimal])){ return $false }
    foreach($d in $script:YumShippedDefaultGoalsGB){ if([double]$SavedGoal -eq [double]$d){ return $true } }
    return $false
}

# 5.28.9 (G1): the installed RAM comes from Get-YumInstalledRamGB (Core\Games.ps1, shared with the game results - I3).

function Get-YumAutoMemoryGoalGB {
    # 5.28.9 (G1, CEO): the automatic goal - a share of the installed RAM by mode (Safe 3/8, Balanced 1/2,
    # Aggressive 5/8), rounded down to 0.5 GB, at least 1 GB. 16 GB: 6 / 8 / 10. 0 when the RAM is unknown.
    param([double]$InstalledGB,[string]$Mode='Balanced')
    if($InstalledGB -le 0){ return 0.0 }
    $share=switch($Mode){ 'Safe'{0.375} 'Aggressive'{0.625} default{0.5} }
    return [math]::Max(1.0,[math]::Floor($InstalledGB*$share*2)/2)
}

function Update-YumAutoMemoryGoal {
    # 5.28.9 (G1): while the goal is automatic (MemoryGoalAuto), set it for this PC and the mode. Does not save.
    # Returns $true when the goal changed.
    param([string]$Mode)
    if(-not [bool]$script:Yum.Config['MemoryGoalAuto']){ return $false }
    if(-not $Mode){ $Mode=[string]$script:Yum.Config['Mode'] }
    $g=Get-YumAutoMemoryGoalGB -InstalledGB (Get-YumInstalledRamGB) -Mode $Mode
    if($g -le 0){ return $false }
    $changed=([double]$script:Yum.Config['MinimumAvailableGB'] -ne $g)
    $script:Yum.Config['MinimumAvailableGB']=[double]$g; $script:Yum.Config['CleanupTargetAvailableGB']=[double]$g
    return $changed
}

function Get-YumAutoMemoryGoalNote {
    # 5.28.9 (G1, CEO): the line under the goal in Settings while it is automatic ('' when the RAM is unknown).
    $gb=Get-YumInstalledRamGB
    if($gb -le 0){ return '' }
    return ('Set for your {0} GB PC. You can change it any time.' -f $gb.ToString('0.#',[Globalization.CultureInfo]::InvariantCulture))
}

function Update-YumConfigValue {
    param([Parameter(Mandatory)][string]$Name,$Value)
    $script:Yum.Config[$Name] = $Value
    # 5.28.5: inside Use-YumConfigBatch the file is written once at the end (Settings Apply wrote it ~40 times).
    if ($script:Yum['ConfigSaveHeld']) { $script:Yum['ConfigSaveDirty'] = $true; return }
    [void](Save-YumConfig)
}

function Use-YumConfigBatch {
    # Runs Work with config saves held, then saves once (also when Work throws - what was set before stays set).
    param([Parameter(Mandatory)][scriptblock]$Work)
    $outer = [bool]$script:Yum['ConfigSaveHeld']
    $script:Yum['ConfigSaveHeld'] = $true
    try { . $Work }
    finally {
        if (-not $outer) { $script:Yum['ConfigSaveHeld'] = $false; if ($script:Yum['ConfigSaveDirty']) { $script:Yum['ConfigSaveDirty'] = $false; [void](Save-YumConfig) } }
    }
}

function Add-YumConfiguredName {
    param(
        [ValidateSet('KnownGames','ProtectedProcesses','OptionalBackgroundProcesses')][string]$List,
        [Parameter(Mandatory)][string]$Name
    )

    $value = ($Name -replace '\.exe$','').Trim()
    if ([string]::IsNullOrWhiteSpace($value)) { return $false }

    # Process names only — never accept a path or wildcard/special filename syntax.
    if ($value -match '[\\/:*?"<>|]') { return $false }
    if ($value.Length -gt 128) { return $false }

    $current = @($script:Yum.Config[$List])
    foreach ($existing in $current) {
        if ([string]$existing -ieq $value) {
            return $true
        }
    }

    $script:Yum.Config[$List] = @($current + $value)
    [void](Save-YumConfig)
    Write-YumLog ("{0} added: {1}" -f $List,$value)
    return $true
}

function Remove-YumConfiguredName {
    param(
        [ValidateSet('KnownGames','ProtectedProcesses','OptionalBackgroundProcesses')][string]$List,
        [Parameter(Mandatory)][string[]]$Names
    )

    $keep = New-Object System.Collections.Generic.List[string]
    foreach ($existing in @($script:Yum.Config[$List])) {
        $remove = $false
        foreach ($name in $Names) {
            if ([string]$existing -ieq [string]$name) { $remove = $true; break }
        }
        if (-not $remove) { [void]$keep.Add([string]$existing) }
    }

    $script:Yum.Config[$List] = $keep.ToArray()
    [void](Save-YumConfig)
}

function Get-YumOptionalServices {
    @($script:Yum.Config.OptionalServices)
}

# 5.28.9: moved here from Core\ClamAv.ps1 - Guard runs in the controller worker, which loads Config.ps1 but not ClamAv.ps1,
# so it could not leave its own quarantine folder out of the file check.
function Get-YumClamAvPaths {
    # <YUMRAM settings>\clamav: quarantine and scan state (the name is from when ClamAV was used; kept so nothing moves).
    $base=Join-Path $script:Yum.ConfigDirectory 'clamav'
    $q=Join-Path $base 'quarantine'
    foreach($d in $base,$q){ if(-not [IO.Directory]::Exists($d)){ [void][IO.Directory]::CreateDirectory($d) } }
    return [pscustomobject]@{Base=$base;Engine=(Join-Path $base 'engine');Database=(Join-Path $base 'database');Quarantine=$q;QuarantineIndex=(Join-Path $q 'index.json');Log=(Join-Path $base 'last-scan.txt');State=(Join-Path $base 'state.json')}
}
