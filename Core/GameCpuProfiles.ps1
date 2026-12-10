#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #13): per-game CPU profiles - advanced, off until the user makes one.
#
# A profile names a game's programs (exact .exe names) and says which logical processors it should use and, optionally,
# its priority. YUMRAM applies it each time one of those programs starts and puts everything back when it closes.
#  - Topology comes from Windows itself (GetSystemCpuSetInformation + GetLogicalProcessorInformationEx): processor
#    group, logical processor, physical core, SMT siblings, efficiency class (P/E), last-level cache group and its size,
#    NUMA node, parked state. Nothing is guessed from CPU numbering; a preset that the topology does not support is not
#    offered (P/E only on hybrid CPUs, one-per-core only with SMT, cache groups only with more than one).
#  - Two ways, kept apart: CPU Sets (recommended - a soft preference Windows can still override for power management)
#    and hard affinity (advanced - the game may run only there; one processor group only).
#  - Priority: unchanged by default; Below normal / Normal / Above normal / High (the UI asks first). Real-time is
#    never offered and never set.
#  - Anti-cheat: if Windows refuses (access denied), YUMRAM reports "protected by its anti-cheat" and stops - no
#    injection, no retries, no bypass.
#  - Ownership: originals are recorded per process (PID + start time, so a reused PID is never touched) and written to
#    game-cpu-state.json before anything changes. YUMRAM restores only values that are still exactly what it set: when
#    the game or another tool changed a value since, that newer choice stays (and the status says so). Restored when
#    the program closes, when the profile is turned off / edited / deleted, when YUMRAM closes, and at the next start
#    after a crash. Never reapplied in a loop.
#  - CPU care never touches the game; while a profile limits a game's processors, CPU care does not "make room" by
#    moving busy background programs (its core choice could clash with the profile) and leaves the profile's programs
#    alone - it still lowers busy background programs' priority. One owner per process.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }
if(-not ('YumRamCpuSets' -as [type])){
    Add-YumCompiledType -TypeName 'YumRamCpuSets' -Source @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class YumRamCpuSets
{
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetSystemCpuSetInformation(IntPtr info, uint length, out uint returned, IntPtr process, uint flags);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetLogicalProcessorInformationEx(int rel, IntPtr buf, ref uint len);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessDefaultCpuSets(IntPtr h, uint[] ids, uint count, out uint required);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetProcessDefaultCpuSets(IntPtr h, uint[] ids, uint count);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessAffinityMask(IntPtr h, out UIntPtr process, out UIntPtr system);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetProcessAffinityMask(IntPtr h, UIntPtr mask);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint GetPriorityClass(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetPriorityClass(IntPtr h, uint cls);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);

    const uint QUERY_LIMITED = 0x1000, SET_LIMITED = 0x2000, SET_INFO = 0x0200;

    public class CpuSet { public uint Id; public int Group; public int Logical; public int Core; public int Cache; public int Numa; public int Class; public bool Parked; public bool Allocated; }
    public class Cache { public int Group; public ulong Mask; public uint SizeKB; }

    public static List<CpuSet> List()
    {
        var list = new List<CpuSet>(); uint need;
        GetSystemCpuSetInformation(IntPtr.Zero, 0, out need, IntPtr.Zero, 0);
        if (need == 0) return list;
        IntPtr buf = Marshal.AllocHGlobal((int)need);
        try {
            if (!GetSystemCpuSetInformation(buf, need, out need, IntPtr.Zero, 0)) return list;
            int off = 0;
            while (off < need) {
                IntPtr p = new IntPtr(buf.ToInt64() + off);
                int size = Marshal.ReadInt32(p, 0); int type = Marshal.ReadInt32(p, 4);
                if (type == 0) { // CpuSetInformation
                    byte flags = Marshal.ReadByte(p, 19);
                    list.Add(new CpuSet { Id = (uint)Marshal.ReadInt32(p, 8), Group = (ushort)Marshal.ReadInt16(p, 12), Logical = Marshal.ReadByte(p, 14), Core = Marshal.ReadByte(p, 15),
                        Cache = Marshal.ReadByte(p, 16), Numa = Marshal.ReadByte(p, 17), Class = Marshal.ReadByte(p, 18), Parked = (flags & 1) != 0, Allocated = (flags & 2) != 0 });
                }
                if (size <= 0) break; off += size;
            }
        } finally { Marshal.FreeHGlobal(buf); }
        return list;
    }

    public static List<Cache> Caches()
    {
        // Last-level (L3) caches with every processor group they cover - the size tells a 3D V-Cache die apart.
        var list = new List<Cache>(); uint len = 0;
        GetLogicalProcessorInformationEx(2, IntPtr.Zero, ref len);   // RelationCache
        if (len == 0) return list;
        IntPtr buf = Marshal.AllocHGlobal((int)len);
        try {
            if (!GetLogicalProcessorInformationEx(2, buf, ref len)) return list;
            int off = 0;
            while (off < len) {
                IntPtr p = new IntPtr(buf.ToInt64() + off);
                int size = Marshal.ReadInt32(p, 4);
                byte level = Marshal.ReadByte(p, 8); uint bytes = (uint)Marshal.ReadInt32(p, 12); int ctype = Marshal.ReadInt32(p, 16);
                if (level == 3 && (ctype == 0 || ctype == 2)) {
                    int groups = (ushort)Marshal.ReadInt16(p, 38); if (groups < 1) groups = 1;
                    for (int g = 0; g < groups && 40 + g * 16 + 10 <= size; g++)
                        list.Add(new Cache { Mask = (ulong)Marshal.ReadInt64(p, 40 + g * 16), Group = (ushort)Marshal.ReadInt16(p, 48 + g * 16), SizeKB = bytes / 1024 });
                }
                if (size <= 0) break; off += size;
            }
        } finally { Marshal.FreeHGlobal(buf); }
        return list;
    }

    static int Fail(IntPtr h) { int e = Marshal.GetLastWin32Error(); if (h != IntPtr.Zero) CloseHandle(h); return e == 0 ? 31 : e; }

    public static int GetSets(int pid, out uint[] ids)
    {
        ids = new uint[0];
        IntPtr h = OpenProcess(QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return Fail(h);
        uint need;
        if (GetProcessDefaultCpuSets(h, null, 0, out need)) { CloseHandle(h); return 0; }   // none set: Windows decides
        if (Marshal.GetLastWin32Error() != 122 || need == 0) return Fail(h);                 // 122 = buffer too small
        var buf = new uint[need];
        if (!GetProcessDefaultCpuSets(h, buf, need, out need)) return Fail(h);
        CloseHandle(h); ids = buf; return 0;
    }

    public static int SetSets(int pid, uint[] ids)
    {
        IntPtr h = OpenProcess(SET_LIMITED | QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return Fail(h);
        bool ok = (ids == null || ids.Length == 0) ? SetProcessDefaultCpuSets(h, null, 0) : SetProcessDefaultCpuSets(h, ids, (uint)ids.Length);
        if (!ok) return Fail(h);
        CloseHandle(h); return 0;
    }

    public static int GetAffinity(int pid, out ulong mask, out ulong system)
    {
        mask = 0; system = 0;
        IntPtr h = OpenProcess(QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return Fail(h);
        UIntPtr m, s; if (!GetProcessAffinityMask(h, out m, out s)) return Fail(h);
        CloseHandle(h); mask = m.ToUInt64(); system = s.ToUInt64(); return 0;
    }

    public static int SetAffinity(int pid, ulong mask)
    {
        IntPtr h = OpenProcess(SET_INFO | QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return Fail(h);
        if (!SetProcessAffinityMask(h, new UIntPtr(mask))) return Fail(h);
        CloseHandle(h); return 0;
    }

    public static int GetPriority(int pid, out uint cls)
    {
        cls = 0;
        IntPtr h = OpenProcess(QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return Fail(h);
        cls = GetPriorityClass(h); if (cls == 0) return Fail(h);
        CloseHandle(h); return 0;
    }

    public static int SetPriority(int pid, uint cls)
    {
        if (cls == 0x100) return 87;   // REALTIME_PRIORITY_CLASS: never
        IntPtr h = OpenProcess(SET_INFO | QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return Fail(h);
        if (!SetPriorityClass(h, cls)) return Fail(h);
        CloseHandle(h); return 0;
    }

    public static long StartTime(int pid)
    {
        IntPtr h = OpenProcess(QUERY_LIMITED, false, pid); if (h == IntPtr.Zero) return -1;
        long c, e, k, u; bool ok = GetProcessTimes(h, out c, out e, out k, out u); CloseHandle(h);
        return ok ? c : -1;
    }
}
'@
}

# Swappable for tests (a simulated PC): every call that reads or changes something goes through here.
$script:YumCpuApi=@{
    List      = { @([YumRamCpuSets]::List()) }
    Caches    = { @([YumRamCpuSets]::Caches()) }
    GetSets   = { param([int]$ProcessId) $ids=$null; $e=[YumRamCpuSets]::GetSets($ProcessId,[ref]$ids); @{Error=$e;Ids=@($ids)} }
    SetSets   = { param([int]$ProcessId,[uint32[]]$Ids) [YumRamCpuSets]::SetSets($ProcessId,$Ids) }
    GetMask   = { param([int]$ProcessId) $m=[uint64]0;$s=[uint64]0; $e=[YumRamCpuSets]::GetAffinity($ProcessId,[ref]$m,[ref]$s); @{Error=$e;Mask=$m;System=$s} }
    SetMask   = { param([int]$ProcessId,[uint64]$Mask) [YumRamCpuSets]::SetAffinity($ProcessId,$Mask) }
    GetPrio   = { param([int]$ProcessId) $c=[uint32]0; $e=[YumRamCpuSets]::GetPriority($ProcessId,[ref]$c); @{Error=$e;Class=$c} }
    SetPrio   = { param([int]$ProcessId,[uint32]$Class) [YumRamCpuSets]::SetPriority($ProcessId,$Class) }
    StartTime = { param([int]$ProcessId) [YumRamCpuSets]::StartTime($ProcessId) }
    Processes = { $me=[Diagnostics.Process]::GetCurrentProcess().SessionId; @([Diagnostics.Process]::GetProcesses() | Where-Object { $_.SessionId -eq $me -and $_.Id -ne $PID } | ForEach-Object { [pscustomobject]@{Id=$_.Id;Name=$_.ProcessName} }) }
}
$script:YumCpuPriorityClasses=[ordered]@{ BelowNormal=[uint32]0x4000; Normal=[uint32]0x20; AboveNormal=[uint32]0x8000; High=[uint32]0x80 }
$script:YumCpuProfileModes=@('CpuSets','Affinity','None')

#---------------------------------------------------------------- topology
function Get-YumCpuTopology {
    # Every logical processor as Windows reports it. Cached; -Refresh reads again.
    param([switch]$Refresh)
    if(-not $Refresh -and $null -ne $script:Yum -and $null -ne $script:Yum['CpuTopology']){ return $script:Yum['CpuTopology'] }
    $sets=@(); $caches=@()
    try{ $sets=@(& $script:YumCpuApi.List) }catch{}
    try{ $caches=@(& $script:YumCpuApi.Caches) }catch{}
    $cpus=New-Object System.Collections.Generic.List[object]
    foreach($s in @($sets | Sort-Object Group,Logical)){
        $kb=0; foreach($c in $caches){ if([int]$c.Group -eq [int]$s.Group -and [int]$s.Logical -lt 64 -and ([uint64]$c.Mask -band ([uint64]1 -shl [int]$s.Logical)) -ne 0){ $kb=[int]$c.SizeKB; break } }
        $cpus.Add([pscustomobject]@{ Id=[uint32]$s.Id; Group=[int]$s.Group; Index=[int]$s.Logical; Key=('{0}:{1}' -f [int]$s.Group,[int]$s.Logical)
            Core=('{0}:{1}' -f [int]$s.Group,[int]$s.Core); Cache=('{0}:{1}' -f [int]$s.Group,[int]$s.Cache); CacheKB=$kb; Numa=[int]$s.Numa; Class=[int]$s.Class; Parked=[bool]$s.Parked; Thread=0; Label='' })
    }
    $groups=@($cpus | ForEach-Object { $_.Group } | Sort-Object -Unique)
    $coreKeys=New-Object System.Collections.Generic.List[string]
    foreach($c in $cpus){ if(-not $coreKeys.Contains($c.Core)){ $coreKeys.Add($c.Core) } }
    $byCore=@{}; foreach($c in $cpus){ if(-not $byCore.ContainsKey($c.Core)){ $byCore[$c.Core]=0 }; $c.Thread=$byCore[$c.Core]; $byCore[$c.Core]=$byCore[$c.Core]+1 }
    foreach($c in $cpus){ $c.Label=$(if($groups.Count -gt 1){ 'Group {0} CPU {1}' -f $c.Group,$c.Index }else{ 'CPU {0}' -f $c.Index }) }
    $classes=@($cpus | ForEach-Object { $_.Class } | Sort-Object -Unique)
    $cacheKeys=New-Object System.Collections.Generic.List[string]; foreach($c in $cpus){ if(-not $cacheKeys.Contains($c.Cache)){ $cacheKeys.Add($c.Cache) } }
    $cacheInfo=@(foreach($k in $cacheKeys){ $m=@($cpus | Where-Object { $_.Cache -eq $k }); [pscustomobject]@{Key=$k;KB=[int]($m | Measure-Object CacheKB -Maximum).Maximum;Cpus=$m.Count;Cores=@($m | ForEach-Object { $_.Core } | Sort-Object -Unique).Count} })
    # One group with clearly more cache than the others (AMD X3D: 96 MB vs 32 MB). Never assumed from CCD numbering.
    $big=$null
    if($cacheInfo.Count -gt 1){ $sorted=@($cacheInfo | Sort-Object KB -Descending); if([int]$sorted[0].KB -gt 0 -and [int]$sorted[0].KB -ge 1.5*[int]$sorted[1].KB){ $big=$sorted[0].Key } }
    $t=[pscustomobject]@{
        Supported=($cpus.Count -gt 0); Cpus=$cpus.ToArray(); Groups=$groups.Count; Cores=$coreKeys.Count; CoreKeys=$coreKeys.ToArray()
        Smt=(@($byCore.Values | Where-Object { $_ -gt 1 }).Count -gt 0); Hybrid=($classes.Count -gt 1); MinClass=$(if($classes.Count){[int]$classes[0]}else{0}); MaxClass=$(if($classes.Count){[int]$classes[-1]}else{0})
        CacheGroups=$cacheInfo; BigCache=$big; Parked=@($cpus | Where-Object { $_.Parked }).Count }
    if($null -ne $script:Yum){ $script:Yum['CpuTopology']=$t }
    return $t
}

function Get-YumCpuTopologyText {
    param($Topology=(Get-YumCpuTopology))
    if(-not $Topology.Supported){ return 'Windows did not report this PC''s processor layout (CPU Sets are not available), so per-game CPU profiles cannot be used here.' }
    $parts=@(('{0} cores / {1} logical processors' -f $Topology.Cores,@($Topology.Cpus).Count))
    $parts+=$(if($Topology.Smt){'SMT / Hyper-Threading on'}else{'no SMT (one logical processor per core)'})
    if($Topology.Hybrid){ $parts+=('performance and efficiency cores ({0} P / {1} E)' -f @($Topology.Cpus | Where-Object { $_.Class -eq $Topology.MaxClass -and $_.Thread -eq 0 }).Count,@($Topology.Cpus | Where-Object { $_.Class -eq $Topology.MinClass -and $_.Thread -eq 0 }).Count) }
    $cg=@($Topology.CacheGroups)
    if($cg.Count -gt 1){ $parts+=('{0} cache groups ({1})' -f $cg.Count,(($cg | ForEach-Object { if($_.KB){ '{0} MB' -f [math]::Round($_.KB/1024) }else{ '?' } }) -join ' + ')) }
    elseif($cg.Count -eq 1 -and [int]$cg[0].KB -gt 0){ $parts+=('one {0} MB L3 cache' -f [math]::Round([int]$cg[0].KB/1024)) }
    if($Topology.Groups -gt 1){ $parts+=('{0} processor groups' -f $Topology.Groups) }
    return ($parts -join '  •  ')
}

function Get-YumCpuPresets {
    # The choices this PC's layout supports, in the order shown. Key, Name, Help.
    param($Topology=(Get-YumCpuTopology))
    $out=New-Object System.Collections.Generic.List[object]
    $add={ param($k,$n,$h) $out.Add([pscustomobject]@{Key=$k;Name=$n;Help=$h}) }
    & $add 'All' 'All processors (Windows decides)' 'No limit - Windows schedules the game as usual. Use this to compare against.'
    if(-not $Topology.Supported -or @($Topology.Cpus).Count -lt 2){ & $add 'Custom' 'Pick processors myself' 'Tick the processors below.'; return $out.ToArray() }
    $c0=@($Topology.Cpus)[0]; $c1=@($Topology.Cpus)[1]
    & $add 'NoCpu0' ('All except {0}' -f $c0.Label) ('{0} also handles much of Windows'' own interrupt and driver work on many PCs. Some games run smoother without it, many show no difference - test it.' -f $c0.Label)
    $sib=($c0.Core -eq $c1.Core)
    & $add 'NoCpu01' ('All except {0} and {1}{2}' -f $c0.Label,$c1.Label,$(if($sib){' (the whole first core)'}else{''})) $(if($sib){'On this PC they are the two halves (SMT threads) of the same physical core.'}else{'On this PC they are two different physical cores.'})
    if($Topology.Smt){ & $add 'OnePerCore' 'One logical processor per core (like SMT off)' 'Uses the first thread of every physical core, so no two game threads share a core. Not the same as turning SMT off in the BIOS; whether it helps depends on the game.' }
    if($Topology.Hybrid){
        & $add 'PCores' 'Performance cores only' 'Keeps the game off the efficiency cores. Windows'' Thread Director usually does this well already - test it.'
        & $add 'ECores' 'Efficiency cores only' 'For a light game or a launcher you want out of the way; slower for demanding games.'
    }
    $cg=@($Topology.CacheGroups)
    if($cg.Count -gt 1){
        $i=0
        foreach($g in $cg){
            $i++
            $size=$(if($g.KB){' - {0} MB L3' -f [math]::Round([int]$g.KB/1024)}else{''})
            $isBig=($Topology.BigCache -eq $g.Key)
            & $add ('Cache:'+$g.Key) ('Cache group {0} only ({1} cores{2}){3}' -f $i,$g.Cores,$size,$(if($isBig){' - the large-cache die'}else{''})) $(if($isBig){'This group has much more L3 cache (for example AMD 3D V-Cache, as Windows reports it). Many games are faster on it.'}else{'Keeps the game on cores that share one L3 cache, so its threads do not talk across dies.'})
        }
    }
    & $add 'Custom' 'Pick processors myself' 'Tick the processors below. Grouped by physical core; P/E class and cache group as Windows reports them.'
    return $out.ToArray()
}

function Resolve-YumCpuSelection {
    # The logical processors a profile means on THIS PC. @{Cpus;Error}. Never empty (empty means "all" to Windows).
    param($GameProfile,$Topology=(Get-YumCpuTopology))
    $cpus=@($Topology.Cpus)
    if(-not $Topology.Supported){ return @{Cpus=@();Error='Windows did not report the processor layout.'} }
    $p=[string]$GameProfile.Preset
    $sel=switch -Regex ($p){
        '^All$'        { $cpus }
        '^NoCpu0$'     { @($cpus | Select-Object -Skip 1) }
        '^NoCpu01$'    { @($cpus | Select-Object -Skip 2) }
        '^OnePerCore$' { if($Topology.Smt){ @($cpus | Where-Object { $_.Thread -eq 0 }) }else{ $null } }
        '^PCores$'     { if($Topology.Hybrid){ @($cpus | Where-Object { $_.Class -eq $Topology.MaxClass }) }else{ $null } }
        '^ECores$'     { if($Topology.Hybrid){ @($cpus | Where-Object { $_.Class -eq $Topology.MinClass }) }else{ $null } }
        '^Cache:(.+)$' { $k=$Matches[1]; $m=@($cpus | Where-Object { $_.Cache -eq $k }); if($m.Count -and @($Topology.CacheGroups).Count -gt 1){ $m }else{ $null } }
        '^Custom$'     { $want=@($GameProfile.Cpus | ForEach-Object { [string]$_ }); @($cpus | Where-Object { $want -contains $_.Key }) }
        default        { $null }
    }
    if($null -eq $sel){ return @{Cpus=@();Error=('"{0}" does not fit this PC''s processor layout - pick another choice.' -f $p)} }
    $sel=@($sel)
    if($sel.Count -eq 0){ return @{Cpus=@();Error='No processor is selected.'} }
    if([string]$GameProfile.Mode -eq 'Affinity' -and @($sel | ForEach-Object { $_.Group } | Sort-Object -Unique).Count -gt 1){ return @{Cpus=@();Error='Hard affinity works within one processor group. Pick processors of one group, or use CPU Sets.'} }
    return @{Cpus=$sel;Error=''}
}

#---------------------------------------------------------------- profiles (game-cpu-profiles.json)
function Get-YumGameCpuProfilePath { Join-Path ([string]$script:Yum.ConfigDirectory) 'game-cpu-profiles.json' }
function Get-YumGameCpuStatePath   { Join-Path ([string]$script:Yum.ConfigDirectory) 'game-cpu-state.json' }

function New-YumGameCpuProfile {
    param([string]$Name='New profile',[string[]]$Programs=@())
    [pscustomobject]@{ Name=$Name; Enabled=$true; Programs=@($Programs); Mode='CpuSets'; Preset='All'; Cpus=@(); Priority='Unchanged'; DelaySeconds=0 }
}

function ConvertTo-YumGameCpuProfile {
    # Validates one profile (from the file, an import or the editor). @{Profile;Problems}.
    param($InputObject)
    $prob=New-Object System.Collections.Generic.List[string]
    $get={ param($n,$d) try{ if($null -ne $InputObject.PSObject.Properties[$n] -and $null -ne $InputObject.$n){ return $InputObject.$n } }catch{}; return $d }
    $name=([string](& $get 'Name' '')).Trim()
    if(-not $name -or $name.Length -gt 60){ $prob.Add('Give the profile a name (up to 60 characters).') }
    $progs=New-Object System.Collections.Generic.List[string]
    foreach($x in @(& $get 'Programs' @())){
        $n=([string]$x).Trim() -replace '(?i)\.exe$',''
        if(-not $n){ continue }
        if($n -notmatch '^[\w .()+&!\-]{1,80}$'){ $prob.Add(('"{0}" is not a program name - use the .exe name only, without a folder.' -f $n)); continue }
        if(-not $progs.Contains($n.ToLowerInvariant())){ $progs.Add($n.ToLowerInvariant()) }
    }
    if($progs.Count -eq 0){ $prob.Add('Name at least one program (the game''s .exe name).') }
    if($progs.Count -gt 16){ $prob.Add('At most 16 programs per profile.') }
    $mode=[string](& $get 'Mode' 'CpuSets'); if($mode -notin $script:YumCpuProfileModes){ $prob.Add(('Unknown way "{0}".' -f $mode)); $mode='CpuSets' }
    $preset=[string](& $get 'Preset' 'All'); if($preset -notmatch '^(All|NoCpu0|NoCpu01|OnePerCore|PCores|ECores|Custom|Cache:\d+:\d+)$'){ $prob.Add(('Unknown processor choice "{0}".' -f $preset)); $preset='All' }
    $cpus=@(@(& $get 'Cpus' @()) | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^\d{1,2}:\d{1,3}$' } | Select-Object -Unique)
    if($preset -eq 'Custom' -and $cpus.Count -eq 0){ $prob.Add('Tick at least one processor.') }
    $prio=[string](& $get 'Priority' 'Unchanged')
    if($prio -match '(?i)real'){ $prob.Add('Real-time priority is never used: it can freeze the mouse, keyboard and Windows itself.'); $prio='Unchanged' }
    elseif($prio -ne 'Unchanged' -and -not $script:YumCpuPriorityClasses.Contains($prio)){ $prob.Add(('Unknown priority "{0}".' -f $prio)); $prio='Unchanged' }
    $delay=0; try{ $delay=[int](& $get 'DelaySeconds' 0) }catch{ $prob.Add('The wait must be a whole number of seconds.') }
    if($delay -lt 0 -or $delay -gt 300){ $prob.Add('The wait must be 0 to 300 seconds.'); $delay=[math]::Max(0,[math]::Min(300,$delay)) }
    if($mode -eq 'None' -and $prio -eq 'Unchanged'){ $prob.Add('This profile changes nothing - pick processors or a priority.') }
    $p=[pscustomobject]@{ Name=$name; Enabled=[bool](& $get 'Enabled' $true); Programs=$progs.ToArray(); Mode=$mode; Preset=$preset; Cpus=@($cpus); Priority=$prio; DelaySeconds=$delay }
    return @{Profile=$p;Problems=$prob.ToArray()}
}

function Get-YumGameCpuProfiles {
    # Valid profiles from the file; a damaged file or entry is skipped (and logged), never half-used.
    $path=Get-YumGameCpuProfilePath
    if(-not (Test-Path -LiteralPath $path)){ return @() }
    try{
        $doc=Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json
        if([int]$doc.Schema -ne 1){ throw ('unknown schema {0}' -f $doc.Schema) }
        $out=@(); foreach($x in @($doc.Profiles)){ $r=ConvertTo-YumGameCpuProfile $x; if($r.Problems.Count -eq 0){ $out+=$r.Profile }else{ try{ Write-YumLog ('Per-game CPU profile skipped ({0}): {1}' -f [string]$x.Name,($r.Problems -join ' ')) }catch{} } }
        return $out
    }catch{ try{ Write-YumLog ('Per-game CPU profiles not read: {0}' -f $_.Exception.Message) }catch{}; return @() }
}

function Save-YumGameCpuProfiles {
    # Writes all profiles (validated, unique names) and tells the engine to re-apply them. Returns problems ('' = ok).
    param([object[]]$Profiles)
    $clean=@(); $names=@{}
    foreach($x in @($Profiles)){
        $r=ConvertTo-YumGameCpuProfile $x
        if($r.Problems.Count){ return ('{0}: {1}' -f [string]$x.Name,($r.Problems -join ' ')) }
        $k=$r.Profile.Name.ToLowerInvariant(); if($names.ContainsKey($k)){ return ('Two profiles are called "{0}".' -f $r.Profile.Name) }; $names[$k]=$true
        $clean+=$r.Profile
    }
    $path=Get-YumGameCpuProfilePath; $tmp=$path+'.tmp'
    ConvertTo-Json -InputObject ([ordered]@{Schema=1;Profiles=@($clean)}) -Depth 6 | Set-Content -LiteralPath $tmp -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $path -Force
    $st=Get-YumGameCpuState; $st.Version=[int]$st.Version+1
    return ''
}

function Export-YumGameCpuProfiles {
    param([Parameter(Mandatory)][string]$Path,[object[]]$Profiles=(Get-YumGameCpuProfiles))
    ConvertTo-Json -InputObject ([ordered]@{Schema=1;Kind='yumram-game-cpu-profiles';Profiles=@($Profiles)}) -Depth 6 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Import-YumGameCpuProfiles {
    # Reads an exported file. @{Profiles;Problems}. Nothing is saved here.
    param([Parameter(Mandatory)][string]$Path)
    try{ $doc=Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json }catch{ return @{Profiles=@();Problems=@('This is not a YUMRAM profile file (not valid JSON).')} }
    if($null -eq $doc.PSObject.Properties['Schema'] -or [int]$doc.Schema -ne 1 -or $null -eq $doc.PSObject.Properties['Profiles']){ return @{Profiles=@();Problems=@('This is not a YUMRAM per-game CPU profile file, or it is from a newer YUMRAM.')} }
    $ok=@(); $bad=@()
    foreach($x in @($doc.Profiles)){ $r=ConvertTo-YumGameCpuProfile $x; if($r.Problems.Count){ $bad+=('{0}: {1}' -f [string]$x.Name,($r.Problems -join ' ')) }else{ $ok+=$r.Profile } }
    return @{Profiles=$ok;Problems=$bad}
}

#---------------------------------------------------------------- engine
function Get-YumGameCpuState {
    if($null -eq $script:Yum['GameCpu']){
        $script:Yum['GameCpu']=[hashtable]::Synchronized(@{ Records=(New-Object System.Collections.ArrayList); Seen=@{}; Done=@{}; Version=0; AppliedVersion=-1; Profiles=@(); Recovered=$false; NextVerify=[datetime]::MinValue; NextScan=[datetime]::MinValue; Status=@{}; Pids=[hashtable]::Synchronized(@{}) })
    }
    return $script:Yum['GameCpu']
}

function Save-YumGameCpuRecords {
    $st=Get-YumGameCpuState; $path=Get-YumGameCpuStatePath
    try{
        if($st.Records.Count -eq 0){ if(Test-Path -LiteralPath $path){ Remove-Item -LiteralPath $path -Force }; return }
        $tmp=$path+'.tmp'; ConvertTo-Json -InputObject @($st.Records.ToArray()) -Depth 5 | Set-Content -LiteralPath $tmp -Encoding UTF8; Move-Item -LiteralPath $tmp -Destination $path -Force
    }catch{ try{ Write-YumLogException -Context 'Saving per-game CPU state failed' -Exception $_.Exception }catch{} }
}

function Set-YumGameCpuStatus {
    param([string]$GameProfile,[string]$Text,[string]$Kind='Info')
    $st=Get-YumGameCpuState; $st.Status[$GameProfile]=[pscustomobject]@{Text=$Text;Kind=$Kind;At=(Get-Date)}
    try{ Write-YumLog ('Per-game CPU profile "{0}": {1}' -f $GameProfile,$Text) }catch{}
}

function Get-YumGameCpuStatus { param([string]$GameProfile) $st=Get-YumGameCpuState; if($st.Status.ContainsKey($GameProfile)){ return $st.Status[$GameProfile] }; return $null }

function Test-YumSameIds { param($A,$B) $a=@(@($A) | ForEach-Object { [uint32]$_ } | Sort-Object); $b=@(@($B) | ForEach-Object { [uint32]$_ } | Sort-Object); return (($a -join ',') -eq ($b -join ',')) }

function Get-YumCpuMask { param($Cpus) $m=[uint64]0; foreach($c in @($Cpus)){ $m=$m -bor ([uint64]1 -shl [int]$c.Index) }; return $m }

function Invoke-YumGameCpuApply {
    # Applies one profile to one process and records exactly what changed. Returns the record or $null.
    param($GameProfile,[int]$ProcessId,[string]$Name,$Topology=(Get-YumCpuTopology))
    $api=$script:YumCpuApi; $st=Get-YumGameCpuState
    $start=[int64](& $api.StartTime $ProcessId); if($start -lt 0){ return $null }   # already gone (or not ours to read)
    $rec=[pscustomobject]@{ Pid=$ProcessId; Start=$start; Name=$Name; Profile=$GameProfile.Name; Mode=[string]$GameProfile.Mode; SetIds=@(); OrigIds=@(); Mask=[uint64]0; OrigMask=[uint64]0; Prio=[uint32]0; OrigPrio=[uint32]0; Changed=@(); Applied=(Get-Date).ToString('o') }
    $done=@(); $denied=$false; $why=''
    if([string]$GameProfile.Mode -ne 'None'){
        $sel=Resolve-YumCpuSelection -GameProfile $GameProfile -Topology $Topology
        if($sel.Error){ Set-YumGameCpuStatus $GameProfile.Name ('not applied to {0}: {1}' -f $Name,$sel.Error) 'Warn'; return $null }
        if([string]$GameProfile.Preset -ne 'All'){
            if([string]$GameProfile.Mode -eq 'CpuSets'){
                $cur=& $api.GetSets $ProcessId
                if([int]$cur.Error -eq 0){
                    $rec.OrigIds=@($cur.Ids); $ids=[uint32[]]@($sel.Cpus | ForEach-Object { [uint32]$_.Id }); $rec.SetIds=@($ids)
                    [void]$st.Records.Add($rec); Save-YumGameCpuRecords   # written BEFORE the change (crash-safe)
                    $e=[int](& $api.SetSets $ProcessId $ids)
                    if($e -eq 0){ $done+=('CPU Sets: {0} of {1} logical processors' -f $ids.Count,@($Topology.Cpus).Count) }else{ $rec.SetIds=@(); if($e -eq 5){ $denied=$true }else{ $why=('CPU Sets refused (error {0})' -f $e) } }
                }elseif([int]$cur.Error -eq 5){ $denied=$true }
            }else{
                $cur=& $api.GetMask $ProcessId
                if([int]$cur.Error -eq 0){
                    $mask=Get-YumCpuMask $sel.Cpus; $mask=$mask -band [uint64]$cur.System
                    if($mask -eq 0){ $why='the chosen processors are not available to this program' }
                    else{
                        $rec.OrigMask=[uint64]$cur.Mask; $rec.Mask=$mask
                        if(-not $st.Records.Contains($rec)){ [void]$st.Records.Add($rec) }; Save-YumGameCpuRecords
                        $e=[int](& $api.SetMask $ProcessId $mask)
                        if($e -eq 0){ $done+=('hard affinity: {0} logical processors' -f @($sel.Cpus).Count) }else{ $rec.Mask=[uint64]0; if($e -eq 5){ $denied=$true }else{ $why=('affinity refused (error {0})' -f $e) } }
                    }
                }elseif([int]$cur.Error -eq 5){ $denied=$true }
            }
        }
    }
    if(-not $denied -and [string]$GameProfile.Priority -ne 'Unchanged'){
        $want=[uint32]$script:YumCpuPriorityClasses[[string]$GameProfile.Priority]
        $cur=& $api.GetPrio $ProcessId
        if([int]$cur.Error -eq 0){
            $rec.OrigPrio=[uint32]$cur.Class; $rec.Prio=$want
            if(-not $st.Records.Contains($rec)){ [void]$st.Records.Add($rec) }; Save-YumGameCpuRecords
            $e=[int](& $api.SetPrio $ProcessId $want)
            if($e -eq 0){ $done+=('priority {0}' -f ($GameProfile.Priority -creplace '([a-z])([A-Z])','$1 $2').ToLowerInvariant()) }else{ $rec.Prio=[uint32]0; if($e -eq 5){ $denied=$true }elseif(-not $why){ $why=('priority refused (error {0})' -f $e) } }
        }elseif([int]$cur.Error -eq 5){ $denied=$true }
    }
    $owns=(@($rec.SetIds).Count -gt 0 -or [uint64]$rec.Mask -ne 0 -or [uint32]$rec.Prio -ne 0)
    if(-not $owns -and $st.Records.Contains($rec)){ $st.Records.Remove($rec); Save-YumGameCpuRecords }
    if($denied){
        if($owns){ [void](Restore-YumGameCpuRecord -Record $rec -Quiet) }   # all or nothing
        Set-YumGameCpuStatus $GameProfile.Name ('not applied to {0}: Windows refused - it is protected by its anti-cheat (YUMRAM does not get around that). Background programs are still held back by CPU care.' -f $Name) 'Warn'
        return $null
    }
    if(-not $owns){
        if($why){ Set-YumGameCpuStatus $GameProfile.Name ('not applied to {0}: {1}.' -f $Name,$why) 'Warn' }
        elseif([string]$GameProfile.Preset -eq 'All' -and [string]$GameProfile.Priority -eq 'Unchanged'){ Set-YumGameCpuStatus $GameProfile.Name ('{0} runs with Windows'' own settings (this profile changes nothing).' -f $Name) 'Info' }
        return $null
    }
    $st.Pids[$ProcessId]=$true
    Set-YumGameCpuStatus $GameProfile.Name ('applied to {0} (PID {1}): {2}{3}.' -f $Name,$ProcessId,($done -join ', '),$(if($why){'; '+$why}else{''})) 'Good'
    return $rec
}

function Restore-YumGameCpuRecord {
    # Puts back what YUMRAM set on one process - only values that are still exactly what it set.
    param($Record,[switch]$Quiet)
    $api=$script:YumCpuApi; $st=Get-YumGameCpuState; $pid_=[int]$Record.Pid
    $back=@(); $kept=@()
    $alive=([int64](& $api.StartTime $pid_) -eq [int64]$Record.Start)
    if($alive){
        if(@($Record.SetIds).Count){
            $cur=& $api.GetSets $pid_
            if([int]$cur.Error -eq 0 -and (Test-YumSameIds $cur.Ids $Record.SetIds)){ if([int](& $api.SetSets $pid_ ([uint32[]]@($Record.OrigIds))) -eq 0){ $back+='processors' } }else{ $kept+='processors' }
        }
        if([uint64]$Record.Mask -ne 0){
            $cur=& $api.GetMask $pid_
            if([int]$cur.Error -eq 0 -and [uint64]$cur.Mask -eq [uint64]$Record.Mask){ if([int](& $api.SetMask $pid_ ([uint64]$Record.OrigMask)) -eq 0){ $back+='processors' } }else{ $kept+='processors' }
        }
        if([uint32]$Record.Prio -ne 0 -and [uint32]$Record.OrigPrio -ne [uint32]0x100){
            $cur=& $api.GetPrio $pid_
            if([int]$cur.Error -eq 0 -and [uint32]$cur.Class -eq [uint32]$Record.Prio){ if([int](& $api.SetPrio $pid_ ([uint32]$Record.OrigPrio)) -eq 0){ $back+='priority' } }else{ $kept+='priority' }
        }
    }
    for($i=$st.Records.Count-1;$i -ge 0;$i--){ $r=$st.Records[$i]; if([int]$r.Pid -eq $pid_ -and [int64]$r.Start -eq [int64]$Record.Start){ $st.Records.RemoveAt($i) } }
    $st.Pids.Remove($pid_)
    Save-YumGameCpuRecords
    if(-not $Quiet -and $alive){
        $t=$(if($back.Count){ 'put back for {0}: {1}' -f $Record.Name,(($back | Select-Object -Unique) -join ' and ') }else{ '' })
        if($kept.Count){ $t=($t+$(if($t){'; '}else{''})+('{0} changed it since, so its own {1} setting stays' -f $Record.Name,(($kept | Select-Object -Unique) -join ' and '))) }
        if($t){ Set-YumGameCpuStatus ([string]$Record.Profile) ($t+'.') 'Info' }
    }
    return $alive
}

function Restore-YumGameCpuProfiles {
    # Everything back (YUMRAM closing, profiles changed). Returns how many processes were restored.
    param([string]$Reason='')
    $st=Get-YumGameCpuState; $n=0
    foreach($r in @($st.Records.ToArray())){ if(Restore-YumGameCpuRecord -Record $r){ $n++ } }
    $script:Yum['GameCpuRestricts']=$false
    if($n -and $Reason){ try{ Write-YumLog ('Per-game CPU profiles: {0} program(s) put back ({1}).' -f $n,$Reason) }catch{} }
    return $n
}

function Restore-YumGameCpuInterrupted {
    # After a crash or forced close: the records written before each change are undone for processes that still run
    # (same PID AND start time) and still have exactly what YUMRAM set.
    $st=Get-YumGameCpuState; $path=Get-YumGameCpuStatePath
    if(-not (Test-Path -LiteralPath $path)){ return 0 }
    $list=@(); try{ $list=@(Get-Content -LiteralPath $path -Raw | ConvertFrom-Json) }catch{ try{ Remove-Item -LiteralPath $path -Force }catch{}; return 0 }
    $n=0
    foreach($r in $list){
        try{
            $rec=[pscustomobject]@{ Pid=[int]$r.Pid; Start=[int64]$r.Start; Name=[string]$r.Name; Profile=[string]$r.Profile; Mode=[string]$r.Mode; SetIds=@($r.SetIds | ForEach-Object { [uint32]$_ }); OrigIds=@($r.OrigIds | ForEach-Object { [uint32]$_ }); Mask=[uint64]$r.Mask; OrigMask=[uint64]$r.OrigMask; Prio=[uint32]$r.Prio; OrigPrio=[uint32]$r.OrigPrio; Changed=@(); Applied=[string]$r.Applied }
            [void]$st.Records.Add($rec)
            if(Restore-YumGameCpuRecord -Record $rec -Quiet){ $n++ }
        }catch{}
    }
    $st.Records.Clear(); Save-YumGameCpuRecords
    if($n){ try{ Write-YumLog ('Per-game CPU profiles: {0} program(s) put back after YUMRAM was closed unexpectedly.' -f $n) }catch{} }
    return $n
}

function Get-YumGameCpuProfileFor {
    # The enabled profile that names this program, or $null.
    param([string]$Name)
    if(-not $Name){ return $null }
    $n=($Name -replace '(?i)\.exe$','').ToLowerInvariant()
    $st=Get-YumGameCpuState
    $list=$(if([int]$st.AppliedVersion -eq [int]$st.Version){ @($st.Profiles) }else{ @(Get-YumGameCpuProfiles) })   # not loaded by the tick yet
    foreach($p in $list){ if([bool]$p.Enabled -and @($p.Programs) -contains $n){ return $p } }
    return $null
}

function Invoke-YumGameCpuProfileTick {
    # About once a second from the controller. Cheap when there are no profiles.
    param([datetime]$Now=(Get-Date))
    $st=Get-YumGameCpuState
    if(-not [bool]$st.Recovered){ $st.Recovered=$true; [void](Restore-YumGameCpuInterrupted) }
    if([int]$st.AppliedVersion -ne [int]$st.Version){
        # First run or the profiles were saved: everything back, then applied fresh from the file.
        if($st.Records.Count){ [void](Restore-YumGameCpuProfiles -Reason 'profiles changed') }
        $st.Profiles=@(Get-YumGameCpuProfiles); $st.Seen.Clear(); $st.Done.Clear(); $st.AppliedVersion=[int]$st.Version
    }
    $profiles=@($st.Profiles | Where-Object { [bool]$_.Enabled })
    if($profiles.Count -eq 0 -and $st.Records.Count -eq 0){ return }
    if($Now -lt [datetime]$st.NextScan){ return }
    $st.NextScan=$Now.AddSeconds(2)
    $procs=@(& $script:YumCpuApi.Processes)
    $alive=@{}; foreach($p in $procs){ $alive[[int]$p.Id]=$p }
    # Programs that closed: their records go (nothing to put back); a reused PID is caught by the start time.
    foreach($r in @($st.Records.ToArray())){
        if(-not $alive.ContainsKey([int]$r.Pid) -or [int64](& $script:YumCpuApi.StartTime ([int]$r.Pid)) -ne [int64]$r.Start){
            for($i=$st.Records.Count-1;$i -ge 0;$i--){ if([object]::ReferenceEquals($st.Records[$i],$r)){ $st.Records.RemoveAt($i) } }
            $st.Pids.Remove([int]$r.Pid); Save-YumGameCpuRecords
            if(@($st.Records.ToArray() | Where-Object { $_.Profile -eq $r.Profile }).Count -eq 0){ Set-YumGameCpuStatus ([string]$r.Profile) ('{0} closed - nothing left to put back.' -f $r.Name) 'Info' }
        }
    }
    foreach($k in @($st.Seen.Keys)){ if(-not $alive.ContainsKey([int]($k -split '\|')[0])){ $st.Seen.Remove($k) } }
    foreach($k in @($st.Done.Keys)){ if(-not $alive.ContainsKey([int]($k -split '\|')[0])){ $st.Done.Remove($k) } }
    $topo=$null
    foreach($p in $procs){
        $prof=Get-YumGameCpuProfileFor -Name ([string]$p.Name); if($null -eq $prof){ continue }
        $key=('{0}|{1}' -f [int]$p.Id,[string]$p.Name)
        if($st.Done.ContainsKey($key)){ continue }
        if(-not $st.Seen.ContainsKey($key)){ $st.Seen[$key]=$Now }
        if(($Now-[datetime]$st.Seen[$key]).TotalSeconds -lt [int]$prof.DelaySeconds){ continue }
        $st.Done[$key]=$true   # one attempt per process: never fight the game or another tool
        if($null -eq $topo){ $topo=Get-YumCpuTopology }
        [void](Invoke-YumGameCpuApply -GameProfile $prof -ProcessId ([int]$p.Id) -Name ([string]$p.Name) -Topology $topo)
    }
    $script:Yum['GameCpuRestricts']=(@($st.Records.ToArray() | Where-Object { @($_.SetIds).Count -or [uint64]$_.Mask -ne 0 }).Count -gt 0)
    # Every ~10 s: did the game or another tool change a value? Then that value is theirs from now on.
    if($Now -ge [datetime]$st.NextVerify -and $st.Records.Count){
        $st.NextVerify=$Now.AddSeconds(10)
        foreach($r in @($st.Records.ToArray())){
            $changed=@()
            if(@($r.SetIds).Count){ $c=& $script:YumCpuApi.GetSets ([int]$r.Pid); if([int]$c.Error -eq 0 -and -not (Test-YumSameIds $c.Ids $r.SetIds)){ $changed+='processors'; $r.SetIds=@() } }
            if([uint64]$r.Mask -ne 0){ $c=& $script:YumCpuApi.GetMask ([int]$r.Pid); if([int]$c.Error -eq 0 -and [uint64]$c.Mask -ne [uint64]$r.Mask){ $changed+='processors'; $r.Mask=[uint64]0 } }
            if([uint32]$r.Prio -ne 0){ $c=& $script:YumCpuApi.GetPrio ([int]$r.Pid); if([int]$c.Error -eq 0 -and [uint32]$c.Class -ne [uint32]$r.Prio){ $changed+='priority'; $r.Prio=[uint32]0 } }
            if($changed.Count){ Save-YumGameCpuRecords; Set-YumGameCpuStatus ([string]$r.Profile) ('{0} (or another program) changed its {1} after YUMRAM set it - YUMRAM leaves that alone and will not put it back.' -f $r.Name,(($changed | Select-Object -Unique) -join ' and ')) 'Warn' }
        }
    }
}

function Get-YumGameCpuSummary {
    # One line for Settings: how many profiles, what is applied right now.
    $profiles=@(Get-YumGameCpuProfiles); $st=Get-YumGameCpuState
    if($profiles.Count -eq 0){ return 'No per-game profiles yet - every game uses Windows'' own scheduling.' }
    $on=@($profiles | Where-Object { $_.Enabled }).Count
    $now=@($st.Records.ToArray() | ForEach-Object { $_.Name } | Select-Object -Unique)
    return ('{0} profile{1} ({2} on){3}' -f $profiles.Count,$(if($profiles.Count -eq 1){''}else{'s'}),$on,$(if($now.Count){'  •  active now: '+($now -join ', ')}else{''}))
}

#---------------------------------------------------------------- "Test this profile" (A/B with YUMRAM's own test game)
# Tools\Bench-CpuCare.ps1 -CpuProfileTest runs the benchmark's test game with "Windows decides" and with the profile's
# processor choice, interleaved in a random order per round, with and without a background load, CPU care off (one
# change at a time). 1 % lows decide, not average FPS. Honest about noise: a difference must be >= 10 % AND the runs
# must not overlap, otherwise "no clear difference". Never adopted automatically - the user decides.
function Get-YumCpuProfileVerdict {
    # $Rows: Case, Candidate ('Default'/'Profile'), Low1Fps (one per run). Returns @{Cases;Overall;Text}.
    param([object[]]$Rows)
    $med={ param([double[]]$v) $s=@($v | Sort-Object); if($s.Count -eq 0){return 0}; $k=[int][math]::Floor($s.Count/2); if($s.Count % 2){return [double]$s[$k]}; return ([double]$s[$k-1]+[double]$s[$k])/2 }
    $cases=@()
    foreach($g in @($Rows | Group-Object Case)){
        $a=@($g.Group | Where-Object { $_.Candidate -eq 'Default' } | ForEach-Object { [double]$_.Low1Fps })
        $b=@($g.Group | Where-Object { $_.Candidate -eq 'Profile' } | ForEach-Object { [double]$_.Low1Fps })
        if($a.Count -eq 0 -or $b.Count -eq 0){ continue }
        $ma=& $med $a; $mb=& $med $b
        $aMin=($a | Measure-Object -Minimum).Minimum; $aMax=($a | Measure-Object -Maximum).Maximum; $bMin=($b | Measure-Object -Minimum).Minimum; $bMax=($b | Measure-Object -Maximum).Maximum
        $enough=($a.Count -ge 2 -and $b.Count -ge 2)   # one run each is too noisy to call (measured: 12 / 16 / 54 FPS for one case)
        $v=$(if(-not $enough){'Same'}elseif($ma -gt 0 -and $mb -ge 1.10*$ma -and $bMin -gt $aMax){'Better'}elseif($ma -gt 0 -and $mb -le 0.90*$ma -and $bMax -lt $aMin){'Worse'}else{'Same'})
        $cases+=[pscustomobject]@{Case=$g.Name;Default=[math]::Round($ma,1);Profile=[math]::Round($mb,1);Change=$(if($ma -gt 0){[math]::Round(($mb-$ma)/$ma*100,0)}else{0});Verdict=$v;Runs=[math]::Min($a.Count,$b.Count)}
    }
    $overall=$(if($cases.Count -eq 0){'None'}elseif(@($cases | Where-Object { $_.Verdict -eq 'Worse' }).Count){'Worse'}elseif(@($cases | Where-Object { $_.Verdict -ne 'Better' }).Count -eq 0){'Better'}elseif(@($cases | Where-Object { $_.Verdict -eq 'Better' }).Count){'Mixed'}else{'Same'})
    $text=switch($overall){
        'Better'{ 'Smoother in every test (1 % lows clearly higher, beyond the run-to-run noise). Worth keeping - then check it in the real game.' }
        'Mixed' { 'Smoother in some tests and no clear difference in the others. Check it in the real game before keeping it.' }
        'Worse' { 'Worse in at least one test (1 % lows clearly lower). Better to leave this choice off.' }
        'Same'  { 'No clear difference - within the run-to-run noise. Windows'' own scheduling is just as good here.' }
        default { 'The test did not produce results.' }
    }
    return @{Cases=$cases;Overall=$overall;Text=$text}
}

function Get-YumGameCpuTestPath { param([string]$Name) Join-Path ([string]$script:Yum.ConfigDirectory) ('cpu-profile-test-{0}.json' -f (($Name -replace '[^\w\-]','_').ToLowerInvariant())) }

function Get-YumGameCpuTestText {
    # The last test of a profile, in one or two lines ('' when never tested).
    param([string]$Name)
    $p=Get-YumGameCpuTestPath -Name $Name
    if(-not (Test-Path -LiteralPath $p)){ return '' }
    try{
        $d=Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
        $cases=@($d.Cases | ForEach-Object { '{0}: {1} -> {2} FPS 1 % low ({3}{4} %)' -f $_.Case,$_.Default,$_.Profile,$(if([double]$_.Change -ge 0){'+'}else{''}),$_.Change })
        return ('Test of {0:g} ({1}): {2}{3}{4}' -f [datetime]$d.Created,[string]$d.Choice,[string]$d.Text,[Environment]::NewLine,($cases -join '  •  '))
    }catch{ return '' }
}

function Start-YumGameCpuProfileTest {
    # Runs the A/B test in its own window (about 7 minutes). CPU care pauses meanwhile, like "Measure games".
    param($GameProfile,$Topology=(Get-YumCpuTopology),[switch]$NoPrompt)
    if([string]$GameProfile.Mode -eq 'None' -or [string]$GameProfile.Preset -eq 'All'){ return [pscustomobject]@{Success=$false;Reason='There is nothing to compare: pick processors for this profile first (priority is not part of the test).'} }
    $sel=Resolve-YumCpuSelection -GameProfile $GameProfile -Topology $Topology
    if($sel.Error){ return [pscustomobject]@{Success=$false;Reason=$sel.Error} }
    $bench=Join-Path ([string]$script:Yum.Root) 'Tools\Bench-CpuCare.ps1'
    if(-not (Test-Path -LiteralPath $bench)){ return [pscustomobject]@{Success=$false;Reason='The game benchmark is not part of this copy of YUMRAM.'} }
    try{ $old=[int]$script:Yum['CpuBenchPid']; if($old -gt 0 -and [int64](Get-Process -Id $old -ErrorAction Stop).StartTime.ToUniversalTime().Ticks -eq [int64]$script:Yum['CpuBenchStart']){ return [pscustomobject]@{Success=$false;Reason='A game benchmark is already running in its own window.'} } }catch{}
    $preset=@(Get-YumCpuPresets -Topology $Topology | Where-Object { $_.Key -eq [string]$GameProfile.Preset })
    $label=$(if($preset.Count){[string]$preset[0].Name}else{'chosen processors'})+$(if([string]$GameProfile.Mode -eq 'Affinity'){', hard affinity'}else{', CPU Sets'})
    if(-not $NoPrompt){
        $msg=('Test "{0}" on this PC?{1}{1}For about 7 minutes YUMRAM runs its own test game, alternately with Windows deciding and with {2}, with and without a background load, and compares the 1 % lows (the stutters you feel). Your programs and the game are not touched, but the PC will be busy and loud. CPU care pauses until it finishes.{1}{1}A test game is not your game: use the result as a hint, then check in the real game.' -f $GameProfile.Name,[Environment]::NewLine,$label)
        $r=[System.Windows.MessageBox]::Show($script:Yum.Window,$msg,'YUMRAM - Test this profile',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
        if($r -ne [System.Windows.MessageBoxResult]::Yes){ return $null }
    }
    $dir=[string]$script:Yum.ConfigDirectory
    $in=Join-Path $dir 'cpu-profile-test-input.json'
    ConvertTo-Json -InputObject ([ordered]@{Name=[string]$GameProfile.Name;Label=$label;Mode=[string]$GameProfile.Mode;Ids=@($sel.Cpus | ForEach-Object { [uint32]$_.Id });Mask=[uint64](Get-YumCpuMask $sel.Cpus);Out=(Get-YumGameCpuTestPath -Name $GameProfile.Name)}) -Depth 4 | Set-Content -LiteralPath $in -Encoding UTF8
    $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $p=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',('"{0}"' -f $bench),'-OutDir',('"{0}"' -f (Join-Path $dir 'cpu-bench-profile')),'-CpuProfileTest',('"{0}"' -f $in),'-Repeat','3') -PassThru
    $script:Yum['CpuBenchPid']=$p.Id; try{ $script:Yum['CpuBenchStart']=[int64]$p.StartTime.ToUniversalTime().Ticks }catch{ $script:Yum['CpuBenchStart']=[int64]0 }
    try{ Restore-YumCpuBalanceAll -Why 'profile test started' }catch{}
    try{ Write-YumLog ('Per-game CPU profile "{0}": test started (PID {1}).' -f $GameProfile.Name,$p.Id) }catch{}
    return [pscustomobject]@{Success=$true;Reason='Testing in its own window (about 7 minutes). The result appears here when it is done.'}
}
