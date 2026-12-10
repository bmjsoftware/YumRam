#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #18): the ransomware guard's fail-safe. Started (hidden) when the guard pauses a program. It waits until
# the pause's time is up or YUMRAM ends - whichever comes first - and then, if the pause is still in the lease file (you
# did not choose End and YUMRAM did not resume it), resumes the program. Only the same process instance: its start time
# must match, so a program that reused the ID is never touched. Does nothing else and exits.
param([int]$Parent,[int]$TargetPid,[long]$StartTime,[int]$Seconds=120,[string]$LeaseFile)
$ErrorActionPreference='SilentlyContinue'
$deadline=[datetime]::UtcNow.AddSeconds([math]::Max(1,$Seconds))
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class YumRansomWatchdog {
    [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] public static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
    [DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr h);
    public static bool ResumeSame(int pid, long start) {
        IntPtr h = OpenProcess(0x0800 | 0x1000, false, pid); if (h == IntPtr.Zero) return false;
        try { long c, e, k, u; return GetProcessTimes(h, out c, out e, out k, out u) && c == start && NtResumeProcess(h) == 0; } finally { CloseHandle(h); }
    }
}
'@
$key='{0}|{1}|' -f $TargetPid,$StartTime
while([datetime]::UtcNow -lt $deadline){
    if(-not (Get-Process -Id $Parent -ErrorAction SilentlyContinue)){ break }   # YUMRAM is gone: nobody can decide any more
    $still=$false; try{ $still=@([IO.File]::ReadAllLines($LeaseFile) | Where-Object { $_.StartsWith($key) }).Count -gt 0 }catch{}
    if(-not $still){ exit 0 }   # decided (End or carry on) or already resumed
    Start-Sleep -Milliseconds 500
}
$lines=@(); try{ $lines=@([IO.File]::ReadAllLines($LeaseFile)) }catch{}
if(@($lines | Where-Object { $_.StartsWith($key) }).Count -eq 0){ exit 0 }
[void][YumRansomWatchdog]::ResumeSame($TargetPid,$StartTime)
try{
    $rest=@($lines | Where-Object { -not $_.StartsWith($key) })
    if($rest.Count){ [IO.File]::WriteAllLines($LeaseFile,[string[]]$rest) } else { [IO.File]::Delete($LeaseFile) }
}catch{}
