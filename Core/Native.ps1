#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }   # 5.15.9: compiled-helper cache
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

if (-not ('YumRamNative' -as [type])) {
    Add-YumCompiledType -TypeName 'YumRamNative' -Source @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class YumRamNative
{
    [StructLayout(LayoutKind.Sequential)]
    public class MEMORYSTATUSEX
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
        public MEMORYSTATUSEX() { dwLength=(uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)); }
    }

    [StructLayout(LayoutKind.Sequential)]
    public class PERFORMANCE_INFORMATION
    {
        public uint cb;
        public ulong CommitTotal;
        public ulong CommitLimit;
        public ulong CommitPeak;
        public ulong PhysicalTotal;
        public ulong PhysicalAvailable;
        public ulong SystemCache;
        public ulong KernelTotal;
        public ulong KernelPaged;
        public ulong KernelNonpaged;
        public uint PageSize;
        public uint HandleCount;
        public uint ProcessCount;
        public uint ThreadCount;
        public PERFORMANCE_INFORMATION() { cb=(uint)Marshal.SizeOf(typeof(PERFORMANCE_INFORMATION)); }
    }

    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX lpBuffer);

    [DllImport("psapi.dll", SetLastError=true)]
    public static extern bool GetPerformanceInfo([In, Out] PERFORMANCE_INFORMATION pPerformanceInformation, uint cb);

    [DllImport("ntdll.dll", SetLastError=false)]
    public static extern int NtSetSystemInformation(int SystemInformationClass, IntPtr SystemInformation, int SystemInformationLength);

    [DllImport("advapi32.dll", SetLastError=true)]
    public static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);

    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);

    [DllImport("advapi32.dll", SetLastError=true)]
    public static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges, IntPtr NewState, uint BufferLength, IntPtr PreviousState, IntPtr ReturnLength);

    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool CloseHandle(IntPtr hObject);

    [StructLayout(LayoutKind.Sequential)]
    public struct LUID { public uint LowPart; public int HighPart; }

    [StructLayout(LayoutKind.Sequential)]
    public struct TOKEN_PRIVILEGES_ONE { public uint PrivilegeCount; public LUID Luid; public uint Attributes; }

    public const uint TOKEN_ADJUST_PRIVILEGES=0x20;
    public const uint TOKEN_QUERY=0x8;
    public const uint SE_PRIVILEGE_ENABLED=0x2;
    public const int SystemMemoryListInformation=80;

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
}
'@
}

function Enable-YumNativePrivilege {
    param([Parameter(Mandatory)][string]$Privilege)
    $token=[IntPtr]::Zero
    try {
        $processHandle=[System.Diagnostics.Process]::GetCurrentProcess().Handle
        if(-not [YumRamNative]::OpenProcessToken($processHandle, ([YumRamNative]::TOKEN_ADJUST_PRIVILEGES -bor [YumRamNative]::TOKEN_QUERY), [ref]$token)){
            return [pscustomobject]@{Success=$false;Error=[Runtime.InteropServices.Marshal]::GetLastWin32Error()}
        }
        $luid=[YumRamNative+LUID]::new()
        if(-not [YumRamNative]::LookupPrivilegeValue($null,$Privilege,[ref]$luid)){
            return [pscustomobject]@{Success=$false;Error=[Runtime.InteropServices.Marshal]::GetLastWin32Error()}
        }
        $tp=[YumRamNative+TOKEN_PRIVILEGES_ONE]::new();$tp.PrivilegeCount=1;$tp.Luid=$luid;$tp.Attributes=[YumRamNative]::SE_PRIVILEGE_ENABLED
        $ptr=[Runtime.InteropServices.Marshal]::AllocHGlobal([Runtime.InteropServices.Marshal]::SizeOf($tp))
        try{
            [Runtime.InteropServices.Marshal]::StructureToPtr($tp,$ptr,$false)
            $ok=[YumRamNative]::AdjustTokenPrivileges($token,$false,$ptr,0,[IntPtr]::Zero,[IntPtr]::Zero)
            $err=[Runtime.InteropServices.Marshal]::GetLastWin32Error()
            return [pscustomobject]@{Success=($ok -and $err -eq 0);Error=$err}
        } finally {[Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)}
    } catch { return [pscustomobject]@{Success=$false;Error=$_.Exception.HResult} }
    finally {if($token -ne [IntPtr]::Zero){[void][YumRamNative]::CloseHandle($token)}}
}

function Invoke-YumSetSystemMemoryListCommand {
    param([Parameter(Mandatory)][ValidateSet(2,3,4,5)][int]$Command)
    $ptr=[IntPtr]::Zero
    try {
        $ptr=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($ptr,$Command)
        $status=[YumRamNative]::NtSetSystemInformation([YumRamNative]::SystemMemoryListInformation,$ptr,4)
        # NTSTATUS failures are negative Int32 values; a direct [uint32] cast throws, so reinterpret the bits.
        [pscustomobject]@{Success=($status -ge 0);Status=$status;ErrorCode=[BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$status),0)}
    } catch { [pscustomobject]@{Success=$false;Status=-1;ErrorCode=$_.Exception.HResult} }
    finally {if($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)}}
}

function Invoke-YumCombineMemory {
    # 5.12: Windows 10+ memory combining (Mem Reduct's "combine memory lists"): the kernel finds identical
    # physical pages across processes and keeps one copy. NtSetSystemInformation(SystemCombinePhysical-
    # MemoryInformation = 130, MEMORY_COMBINE_INFORMATION_EX {Handle, PagesCombined, Flags}).
    # Needs administrator (SeProfileSingleProcessPrivilege). Returns pages combined and MB saved.
    $ptr=[IntPtr]::Zero
    try{
        [void](Enable-YumNativePrivilege -Privilege 'SeProfileSingleProcessPrivilege')
        $ptr=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
        for($i=0;$i -lt 24;$i+=4){[Runtime.InteropServices.Marshal]::WriteInt32($ptr,$i,0)}
        $sw=[Diagnostics.Stopwatch]::StartNew()
        $status=[YumRamNative]::NtSetSystemInformation(130,$ptr,24)
        $ms=$sw.ElapsedMilliseconds
        $pages=[int64][Runtime.InteropServices.Marshal]::ReadInt64($ptr,8)
        [pscustomobject]@{Success=($status -ge 0);Status=$status;PagesCombined=$pages;SavedMB=[math]::Round($pages*4096/1MB,1);Milliseconds=$ms;Reason=$(if($status -ge 0){'Combined {0:N0} identical pages ({1:N0} MB).' -f $pages,($pages*4096/1MB)}else{'Windows didn''t allow this without administrator rights.'})}   # 5.28.8: the status code stays in Status
    }catch{ try{ Write-YumLogException -Context 'Combine memory' -Exception $_.Exception }catch{}; [pscustomobject]@{Success=$false;Status=-1;PagesCombined=0;SavedMB=0;Milliseconds=0;Reason='Windows didn''t combine memory this time.'} }
    finally{ if($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)} }
}

if (-not ('YumRamCacheNative' -as [type])) {
    Add-YumCompiledType -TypeName 'YumRamCacheNative' -Source @'
using System;
using System.Runtime.InteropServices;
public static class YumRamCacheNative {
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool SetSystemFileCacheSize(IntPtr MinimumFileCacheSize, IntPtr MaximumFileCacheSize, int Flags);
}
'@
}

function Invoke-YumTrimSystemFileCache {
    # 5.4: trims the system file cache's working set (SetSystemFileCacheSize(-1,-1)). The pages move to
    # the standby list, so the files stay cached, but they now count as Available RAM. Needs
    # administrator rights (SeIncreaseQuotaPrivilege). Same technique as Mem Reduct's "system working set".
    try {
        $priv=Enable-YumNativePrivilege -Privilege 'SeIncreaseQuotaPrivilege'
        if(-not $priv.Success){return [pscustomobject]@{Success=$false;Status=$priv.Error;Reason='Windows didn''t allow this without administrator rights.';ErrorCategory='Privilege'}}   # 5.28.8: the Win32 code stays in Status
        $ok=[YumRamCacheNative]::SetSystemFileCacheSize([IntPtr](-1),[IntPtr](-1),0)
        if($ok){return [pscustomobject]@{Success=$true;Status=0;Reason='System file cache working set trimmed.';ErrorCategory=''}}
        $code=[Runtime.InteropServices.Marshal]::GetLastWin32Error()
        return [pscustomobject]@{Success=$false;Status=$code;Reason='Windows didn''t trim its file cache this time.';ErrorCategory='NativeMemoryCommand'}
    } catch { try{ Write-YumLogException -Context 'File cache trim' -Exception $_.Exception }catch{}; return [pscustomobject]@{Success=$false;Status=-1;Reason='Windows didn''t trim its file cache this time.';ErrorCategory='NativeMemoryCommand'} }
}

function Test-YumIsElevated {
    try{$id=[Security.Principal.WindowsIdentity]::GetCurrent();return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}catch{return $false}
}

function Get-YumForegroundProcessId {
    try {
        $foregroundPid = [uint32]0
        $hwnd = [YumRamNative]::GetForegroundWindow()
        if ($hwnd -eq [IntPtr]::Zero) { return 0 }
        [void][YumRamNative]::GetWindowThreadProcessId($hwnd, [ref]$foregroundPid)
        return [int]$foregroundPid
    } catch { return 0 }
}

if (-not ('YumRamWorkingSet' -as [type])) {
    Add-YumCompiledType -TypeName 'YumRamWorkingSet' -Source @'
using System;
using System.Runtime.InteropServices;
public static class YumRamWorkingSet
{
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool SetProcessWorkingSetSizeEx(IntPtr hProcess, UIntPtr min, UIntPtr max, uint flags);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GetProcessWorkingSetSizeEx(IntPtr hProcess, out UIntPtr min, out UIntPtr max, out uint flags);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool K32EmptyWorkingSet(IntPtr hProcess);
    [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    // 5.29.3 (D-042): a program is opened for trimming with SET_QUOTA (0x0100) and QUERY_LIMITED (0x1000) only. Process.Handle,
    // used until now, asks for every right, reading the program's memory included. Both give 0, or Windows' error number.
    public static int Limit(int pid, UIntPtr min, UIntPtr max, uint flags)
    {
        IntPtr h = OpenProcess(0x0100 | 0x1000, false, pid); if (h == IntPtr.Zero) return Error();
        try { return SetProcessWorkingSetSizeEx(h, min, max, flags) ? 0 : Error(); } finally { CloseHandle(h); }
    }
    public static int Empty(int pid)
    {
        IntPtr h = OpenProcess(0x0100 | 0x1000, false, pid); if (h == IntPtr.Zero) return Error();
        try { return K32EmptyWorkingSet(h) ? 0 : Error(); } finally { CloseHandle(h); }
    }
    static int Error() { int e = Marshal.GetLastWin32Error(); return e == 0 ? -1 : e; }
}
'@
}

function Invoke-YumReduceWorkingSet {
    # 5.13.1: partial trim for a program larger than the per-pass budget. A hard maximum makes Windows move
    # the pages above it to the standby/modified lists right away (like EmptyWorkingSet, but only part);
    # the limit is removed immediately afterwards (back to the soft defaults), so the program can grow
    # again normally and pages back in what it needs.
    param([Parameter(Mandatory)][System.Diagnostics.Process]$Process,[Parameter(Mandatory)][int64]$ReduceBytes)
    try {
        $before=[int64]$Process.WorkingSet64
        if ($before -lt 100MB) { return [pscustomobject]@{Success=$false;Before=$before;After=$before;Reduced=0;Win32Error=0;Reason='Below threshold'} }
        $keep=[math]::Max([int64]64MB,$before-$ReduceBytes)
        if ($keep -ge $before) { return [pscustomobject]@{Success=$false;Before=$before;After=$before;Reduced=0;Win32Error=0;Reason='Nothing to trim'} }
        $min=[UIntPtr][uint64][math]::Min(16MB,[math]::Floor($keep/4))
        # Soft limits only: QUOTA_LIMITS_HARDWS_MIN_DISABLE (0x2) | QUOTA_LIMITS_HARDWS_MAX_DISABLE (0x8).
        # Measured: Windows trims to exactly the new maximum (2,014 -> 1,314 MB asked 1,314) and the program
        # may grow past it again. Do NOT "restore" the old sizes: the default maximum is ~1.4 MB, and setting
        # it back emptied the whole working set in testing.
        $code=[YumRamWorkingSet]::Limit($Process.Id,$min,[UIntPtr][uint64]$keep,[uint32]10)
        if ($code -ne 0) { return [pscustomobject]@{Success=$false;Before=$before;After=$before;Reduced=0;Win32Error=$code;Reason='Windows didn''t allow this one.'} }   # 5.28.8: the Win32 code stays in Win32Error, not on screen
        $Process.Refresh()
        $after=[int64]$Process.WorkingSet64
        return [pscustomobject]@{Success=$true;Before=$before;After=$after;Reduced=[math]::Max([int64]0,$before-$after);Win32Error=0;Reason='Partly trimmed'}
    } catch {
        return [pscustomobject]@{Success=$false;Before=0;After=0;Reduced=0;Win32Error=$_.Exception.HResult;Reason='Windows didn''t allow this one.'}   # 5.28.8: the code stays in Win32Error
    }
}

function Invoke-YumEmptyWorkingSet {
    param([Parameter(Mandatory)][System.Diagnostics.Process]$Process)
    try {
        $before=[int64]$Process.WorkingSet64
        if ($before -lt 100MB) { return [pscustomobject]@{Success=$false;Before=$before;After=$before;Reduced=0;Win32Error=0;Reason='Below threshold'} }
        $code=[YumRamWorkingSet]::Empty($Process.Id)
        if ($code -ne 0) {
            return [pscustomobject]@{Success=$false;Before=$before;After=$before;Reduced=0;Win32Error=$code;Reason='K32EmptyWorkingSet failed'}
        }
        $Process.Refresh()
        $after=[int64]$Process.WorkingSet64
        $reduced=[math]::Max([int64]0,$before-$after)
        return [pscustomobject]@{Success=$true;Before=$before;After=$after;Reduced=$reduced;Win32Error=0;Reason='Trimmed'}
    } catch {
        return [pscustomobject]@{Success=$false;Before=0;After=0;Reduced=0;Win32Error=$_.Exception.HResult;Reason='Windows didn''t allow this one.'}   # 5.28.8: the code stays in Win32Error
    }
}

# 5.27.8 (user: "program is laggy when running scans updating or cleaning"): background work runs in Windows'
# background mode - low CPU, disk and memory priority for that thread - so scans, updates and cleaning never make the
# PC or YUMRAM's own window stutter (the same mode Windows' own indexer and Defender's background scans use).
if (-not ('YumRamBackground' -as [type])) {
    Add-YumCompiledType -TypeName 'YumRamBackground' -Source @"
using System;
using System.Runtime.InteropServices;
public static class YumRamBackground
{
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentThread();
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetThreadPriority(IntPtr hThread, int nPriority);
    const int THREAD_MODE_BACKGROUND_BEGIN = 0x00010000, THREAD_MODE_BACKGROUND_END = 0x00020000;
    public static bool Enter() { return SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN); }
    public static bool Leave() { return SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_END); }
}
"@
}