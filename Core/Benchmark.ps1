#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.24.0 (user: "should show RAM latency, same with CPU and GPU"; "incorporate OCCT"). A short, read-only speed and
# latency test like AIDA64's cache & memory latency: a random pointer chase through buffers of growing size gives the
# time one dependent read takes from the CPU's L1, L2 and L3 caches and from RAM. RAM type, speed and channels come from
# Windows; the graphics card's PCIe link from nvidia-smi when there is an NVIDIA card.
# 5.28.7 (user: "whole point of the program is to do it itself like OCCT"): OCCT is no longer found, offered or installed -
# YUMRAM's own stability test (below) covers CPU, RAM, the graphics card and its memory, and both together (power supply),
# for 2 minutes, 15 minutes or 1 hour.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot 'TypeCache.ps1') }

function Initialize-YumLatencyType {
    if('YumLatencyBench' -as [type]){ return }
    Add-YumCompiledType -TypeName 'YumLatencyBench' -Source @'
using System; using System.Diagnostics; using System.Threading;
public static class YumLatencyBench {
    // Nanoseconds per dependent read over a buffer of 'bytes': cache lines visited in a random cycle, so the
    // prefetcher cannot guess the next address. Best of 'rounds' runs (least disturbed by other programs).
    public static double ChaseNs(int bytes, int reads, int rounds) {
        const int line = 64; int ints = Math.Max(2, bytes / 4); int step = line / 4; int n = Math.Max(2, ints / step);
        int[] buf = new int[n * step];
        int[] order = new int[n]; for (int i = 0; i < n; i++) order[i] = i;
        var rnd = new Random(12345); for (int i = n - 1; i > 0; i--) { int j = rnd.Next(i + 1); int t = order[i]; order[i] = order[j]; order[j] = t; }
        for (int i = 0; i < n; i++) buf[order[i] * step] = order[(i + 1) % n] * step;
        int p = 0; for (int i = 0; i < n; i++) p = buf[p];   // warm up: page in and fill the caches
        double best = double.MaxValue; var sw = new Stopwatch();
        Thread.CurrentThread.Priority = ThreadPriority.AboveNormal;
        try {
            for (int r = 0; r < rounds; r++) {
                sw.Restart();
                for (int i = 0; i < reads; i += 8) { p = buf[p]; p = buf[p]; p = buf[p]; p = buf[p]; p = buf[p]; p = buf[p]; p = buf[p]; p = buf[p]; }
                sw.Stop();
                double ns = sw.Elapsed.TotalMilliseconds * 1e6 / reads; if (ns < best) best = ns;
            }
        } finally { Thread.CurrentThread.Priority = ThreadPriority.Normal; }
        if (p == -1) Console.Write("");   // keep the chain alive for the optimizer
        return best;
    }
}
'@
}

function Get-YumMemoryInfo {
    # RAM modules from Windows: type, rated / running speed, size and how many channels are filled.
    $mods=@(); try{ $mods=@(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop) }catch{}
    $typeName=@{20='DDR';21='DDR2';24='DDR3';26='DDR4';34='DDR5';35='LPDDR5';30='LPDDR4';29='LPDDR3'}
    $t=''; foreach($m in $mods){ try{ $k=[int]$m.SMBIOSMemoryType; if($typeName.ContainsKey($k)){ $t=$typeName[$k]; break } }catch{} }
    $rated=0; $running=0; $gb=0
    foreach($m in $mods){ try{ $rated=[math]::Max($rated,[int]$m.Speed) }catch{}; try{ if([int]$m.ConfiguredClockSpeed -gt 0){ $running=if($running){[math]::Min($running,[int]$m.ConfiguredClockSpeed)}else{[int]$m.ConfiguredClockSpeed} } }catch{}; try{ $gb+=[double]$m.Capacity/1GB }catch{} }
    $parts=@($mods | ForEach-Object { ([string]$_.PartNumber).Trim() } | Where-Object { $_ } | Select-Object -Unique)
    $sizes=@($mods | ForEach-Object { [math]::Round([double]$_.Capacity/1GB) })
    return [pscustomobject]@{Type=$t;Modules=$mods.Count;Sizes=$sizes;TotalGB=[math]::Round($gb);RatedMTs=$rated;RunningMTs=$running;Parts=$parts;Maker=@($mods | ForEach-Object { ([string]$_.Manufacturer).Trim() } | Where-Object { $_ } | Select-Object -Unique)}
}

function Get-YumJedecCas {
    # Standard CAS latency for a speed grade (what modules run without XMP / EXPO). 0 when unknown.
    param([string]$Type,[int]$MTs)
    $ddr4=@{1600=11;1866=13;2133=15;2400=17;2666=19;2933=21;3200=22}
    $ddr5=@{4800=40;5200=42;5600=46;6000=48;6400=52}
    if($Type -match 'DDR4' -and $ddr4.ContainsKey($MTs)){ return $ddr4[$MTs] }
    if($Type -match 'DDR5' -and $ddr5.ContainsKey($MTs)){ return $ddr5[$MTs] }
    return 0
}

function Get-YumGpuLinkInfo {
    # NVIDIA cards: the PCIe link now and at most, and memory clock (nvidia-smi ships with the driver).
    $smi=@("$env:windir\System32\nvidia-smi.exe","$env:ProgramFiles\NVIDIA Corporation\NVSMI\nvidia-smi.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if(-not $smi){ return @() }
    try{
        $out=@(& $smi '--query-gpu=name,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max,clocks.max.memory,memory.total' '--format=csv,noheader,nounits' 2>$null)
        return @($out | Where-Object { $_ -match ',' } | ForEach-Object { $c=@($_ -split '\s*,\s*'); [pscustomobject]@{Name=$c[0];GenNow=[int]$c[1];GenMax=[int]$c[2];WidthNow=[int]$c[3];WidthMax=[int]$c[4];MemMHz=[int]$c[5];MemMB=[int]$c[6]} })
    }catch{ return @() }
}

function Get-YumSpeedReport {
    # ~6-10 s. Returns health-style rows: @{Name;Text;Advice;State;StateText;Area;Page;ActionText;Count}.
    param($Progress=$null)
    $rows=@()
    $step={ param([string]$s) if($null -ne $Progress){ $Progress.Step=$s; $Progress.Done=[int]$Progress.Done+1 } }
    if($null -ne $Progress){ $Progress.Total=4 }
    Initialize-YumLatencyType
    & $step 'CPU caches'
    $cpu=$null; try{ $cpu=Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1 }catch{}
    $l1=[YumLatencyBench]::ChaseNs(16KB,20000000,3)
    $l2=[YumLatencyBench]::ChaseNs(192KB,20000000,3)
    $l3=[YumLatencyBench]::ChaseNs(1MB,10000000,3)   # bigger than L2 (512 KB-2 MB), inside L3
    & $step 'RAM'
    $ram=[YumLatencyBench]::ChaseNs(256MB,4000000,3)
    $mem=Get-YumMemoryInfo
    & $step 'graphics card'
    $gpus=@(Get-YumGpuLinkInfo)
    $f1={ param([double]$v) if($v -lt 10){ '{0:N1} ns' -f $v }else{ '{0:N0} ns' -f $v } }

    # RAM
    $memName=('{0}{1}' -f $(if($mem.Type){$mem.Type+'-'}else{'RAM '}),$(if($mem.RunningMTs){$mem.RunningMTs}else{$mem.RatedMTs}))
    $chan=if($mem.Modules -ge 2){'dual channel'}elseif($mem.Modules -eq 1){'single channel'}else{''}
    # Fully random reads over 256 MB include the address look-ups (TLB) a game also pays: higher than AIDA64's figure.
    $memState=if($ram -le 120){'Good'}elseif($ram -le 165){'Info'}else{'Warning'}
    $cl=Get-YumJedecCas -Type $mem.Type -MTs $(if($mem.RunningMTs){$mem.RunningMTs}else{$mem.RatedMTs})
    $memAdv=@()
    if($mem.Modules -eq 1){ $memAdv+='Only one memory stick is fitted, so the RAM runs in single channel - half the bandwidth. A second, identical stick doubles it (most noticeable in games and with integrated graphics).' }
    if($mem.RatedMTs -and $mem.RunningMTs -and $mem.RunningMTs -lt $mem.RatedMTs){ $memAdv+=('The sticks are rated {0} MT/s but run at {1}. On a desktop, turn on XMP / EXPO in the BIOS to use the rated speed.' -f $mem.RatedMTs,$mem.RunningMTs) }
    if($cl){ $memAdv+=('At {0} MT/s the standard (JEDEC) timing is CL{1} = {2:N1} ns per read command; XMP/EXPO kits can be faster.' -f $(if($mem.RunningMTs){$mem.RunningMTs}else{$mem.RatedMTs}),$cl,(2000.0*$cl/$(if($mem.RunningMTs){$mem.RunningMTs}else{$mem.RatedMTs}))) }
    $memAdv+='Measured with fully random reads - the worst case, including Windows'' address look-ups - so it is higher than the figure AIDA64 shows. Typical here: 90-120 ns fast desktops, 110-150 ns laptops. Lower is better; the number moves a little between runs and rises while other programs are busy.'
    $rows+=[pscustomobject]@{Name=('RAM latency: {0}' -f (& $f1 $ram));Text=('{0}{5}  •  {1}  •  {2} GB{3}{4}' -f $memName,$(if($chan){$chan}else{'—'}),$mem.TotalGB,$(if(@($mem.Sizes).Count -gt 1){' ({0})' -f ((@($mem.Sizes) | ForEach-Object { "$_ GB" }) -join ' + ')}else{''}),$(if(@($mem.Parts).Count){'  •  '+(@($mem.Parts) -join ', ')}else{''}),$(if($cl){' CL{0}' -f $cl}else{''}));Advice=($memAdv -join ' ');State=$(if($mem.Modules -eq 1 -and $memState -eq 'Good'){'Info'}else{$memState});StateText=$(if($memState -eq 'Good'){'Fast'}elseif($memState -eq 'Info'){'Normal'}else{'Slow'});Area='Speed';Page='';ActionText='';Count=0}

    # CPU caches
    $cpuName=if($cpu){([string]$cpu.Name).Trim()}else{'CPU'}
    $rows+=[pscustomobject]@{Name=('CPU cache latency: L1 {0} • L2 {1} • L3 {2}' -f (& $f1 $l1),(& $f1 $l2),(& $f1 $l3));Text=('{0}{1}' -f $cpuName,$(if($cpu){'  •  {0} cores / {1} threads' -f $cpu.NumberOfCores,$cpu.NumberOfLogicalProcessors}else{''}));Advice='How long the processor waits for data from its own fast memories: L1 (tiny, ~1 ns), L2 (~3-5 ns) and L3 (~10-15 ns), compared with RAM above. If these are much higher than usual, the CPU is probably held back by power saving or heat - plug in the charger and check What''s running for busy programs.';State='Good';StateText='Measured';Area='Speed';Page='';ActionText='';Count=0}

    # Graphics card link
    foreach($g in $gpus){
        $narrow=($g.WidthMax -gt 0 -and $g.WidthNow -gt 0 -and $g.WidthNow -lt $g.WidthMax)
        $adv='The PCIe link is the road between the graphics card and the rest of the PC. Windows slows it down when the card is idle to save power (lower "gen" now is normal); under load it should reach its maximum.'
        # 5.27.5 (user: "determine if desktop or laptop"): the advice depends on which one this is.
        $kind=''; try{ if(Get-Command Get-YumDeviceKind -ErrorAction SilentlyContinue){ $kind=Get-YumDeviceKind } }catch{}
        if($narrow){
            $adv+=switch($kind){
                'Laptop'  { (' It is running at x{0} of x{1} lanes. On laptops this is usually by design (many laptop processors give the graphics chip x8) and costs only a few percent in games - nothing to fix.' -f $g.WidthNow,$g.WidthMax) }
                'Desktop' { (' It is running at x{0} of x{1} lanes. On a desktop, check the card sits in the top full-length slot (the one closest to the processor) and that nothing in the second slot or an M.2 drive shares its lanes - see the motherboard manual.' -f $g.WidthNow,$g.WidthMax) }
                default   { (' It is running at x{0} of x{1} lanes now. Many laptops wire the graphics card with fewer lanes on purpose; on a desktop, check the card sits in the top full-length slot.' -f $g.WidthNow,$g.WidthMax) }
            }
        }
        $rows+=[pscustomobject]@{Name=('Graphics link: PCIe {0}.0 x{1} (now gen {2} x{3})' -f $g.GenMax,$g.WidthMax,$g.GenNow,$g.WidthNow);Text=('{0}  •  {1:N0} GB video memory  •  memory {2:N0} MHz' -f $g.Name,($g.MemMB/1024),$g.MemMHz);Advice=$adv;State='Good';StateText='Measured';Area='Speed';Page='';ActionText='';Count=0}
    }

    # 5.27.0 / 5.28.7: YUMRAM's own stability test - 2 minutes, 15 minutes or 1 hour - for CPU, RAM and the graphics card.
    $rows+=[pscustomobject]@{Name='Stability test: not run yet';Text='2 minutes, 15 minutes or 1 hour: CPU, RAM and graphics card at full load with every answer checked, plus temperature and clock speed';Advice='Finds the errors and overheating that make games crash or the PC freeze - like the stress tests overclockers use, built into YUMRAM. The longer tests also load the processor and graphics card together, which checks the power supply. The PC is busy (fans loud) while it runs; save your work first.';State='Info';StateText='Not run';Area='Speed';Page='stability';ActionText='Run stability test ›';Count=0}
    & $step 'done'
    return [pscustomobject]@{Items=$rows;Checked=(Get-Date);RamNs=$ram;L1=$l1;L2=$l2;L3=$l3;Memory=$mem;Gpus=$gpus}
}

# 5.27.0 (user: "instead of OCCT, build what we need ourselves"): YUMRAM's own stability test, the way Prime95, OCCT and
# MemTest work - every CPU thread repeats a fixed calculation and checks each answer against a known-good one (a wrong
# answer = an unstable CPU: heat, undervolt or overclock), then a block of RAM is filled with patterns and read back.
# Temperature and clock speed are watched meanwhile, so overheating and throttling show up. About 2 minutes.
function Initialize-YumStressType {
    if('YumStress' -as [type]){ return }
    Add-YumCompiledType -TypeName 'YumStress' -Source @'
using System; using System.Threading;
public static class YumStress {
    public sealed class Run { public volatile bool Cancel; public volatile bool CpuDone; public volatile bool RamDone; public volatile bool RamAllocationFailed; public long Iterations; public long CpuErrors; public long RamErrors; public long RamPasses; public long RamMB; }
    static ulong Work(int seed, int rounds) {
        ulong h = 1469598103934665603UL ^ (ulong)seed; double f = 1.0 + seed;
        for (int i = 0; i < rounds; i++) { h ^= (ulong)i; h *= 1099511628211UL; h = (h << 13) | (h >> 51); f = Math.Sqrt(f * f + i) * 1.0000001; }
        return h ^ (ulong)BitConverter.DoubleToInt64Bits(f);
    }
    public static void StartCpu(Run r, int seconds, int threads) {
        var refs = new ulong[32]; for (int i = 0; i < refs.Length; i++) refs[i] = Work(i, 300000);
        DateTime end = DateTime.UtcNow.AddSeconds(seconds); int left = threads;
        for (int t = 0; t < threads; t++) {
            int start = t * 7;
            var th = new Thread(() => {
                int k = start;
                while (!r.Cancel && DateTime.UtcNow < end) { int s = k % refs.Length; if (Work(s, 300000) != refs[s]) Interlocked.Increment(ref r.CpuErrors); Interlocked.Increment(ref r.Iterations); k++; }
                if (Interlocked.Decrement(ref left) == 0) r.CpuDone = true;
            });
            th.IsBackground = true; th.Priority = ThreadPriority.BelowNormal; th.Start();
        }
    }
    static long RamValue(int pass, long index, ref ulong state) {
        if (pass % 3 == 0) return index ^ 0x5A5A5A5A5A5A5A5AL;
        if (pass % 3 == 1) return ~index;
        state ^= state << 13; state ^= state >> 7; state ^= state << 17;
        return (long)state;
    }
    public static void StartRam(Run r, int mb, int passes) { StartRam(r, mb, passes, 0); }
    // 5.28.7: at least "passes" patterns, then more until "seconds" have passed (the 15-minute and 1-hour tests).
    public static void StartRam(Run r, int mb, int passes, int seconds) {
        DateTime end = DateTime.UtcNow.AddSeconds(Math.Max(0, seconds));
        var th = new Thread(() => {
            if (r.Cancel || mb <= 0 || passes <= 0) { r.RamDone = true; return; }
            try {
                // Windows PowerShell 5.1 uses .NET Framework, which limits a single array to 2 GB by default.
                // Keep each long[] at 64 MiB and test the requested total as consecutive blocks instead.
                const long chunkElements = 8L * 1024L * 1024L;
                long n = (long)mb * 1024 * 1024 / 8;
                int chunkCount = (int)((n + chunkElements - 1) / chunkElements);
                var blocks = new long[chunkCount][];
                for (int c = 0; c < chunkCount; c++) {
                    if (r.Cancel) break;
                    long remaining = n - (long)c * chunkElements;
                    int length = (int)Math.Min(chunkElements, remaining);
                    blocks[c] = new long[length];
                }
                if (r.Cancel) { r.RamDone = true; return; }
                r.RamMB = mb;
                for (int p = 0; (p < passes || DateTime.UtcNow < end) && !r.Cancel; p++) {
                    ulong x = 88172645463325252UL ^ (ulong)(p * 7919);
                    for (int c = 0; c < blocks.Length && !r.Cancel; c++) {
                        long offset = (long)c * chunkElements;
                        long[] block = blocks[c];
                        for (int j = 0; j < block.Length; j++) block[j] = RamValue(p, offset + j, ref x);
                    }
                    if (r.Cancel) break;
                    x = 88172645463325252UL ^ (ulong)(p * 7919);
                    for (int c = 0; c < blocks.Length && !r.Cancel; c++) {
                        long offset = (long)c * chunkElements;
                        long[] block = blocks[c];
                        for (int j = 0; j < block.Length; j++) {
                            if (block[j] != RamValue(p, offset + j, ref x)) Interlocked.Increment(ref r.RamErrors);
                        }
                    }
                    if (!r.Cancel) Interlocked.Increment(ref r.RamPasses);
                }
                blocks = null; GC.Collect();
            } catch (OutOfMemoryException) { r.RamMB = 0; r.RamAllocationFailed = true; }
            r.RamDone = true;
        });
        th.IsBackground = true; th.Priority = ThreadPriority.BelowNormal; th.Start();
    }
}
'@
}

# 5.28.7 (user: "do it itself like OCCT"): YUMRAM's own graphics card test, through Direct3D 11 (part of Windows) - every
# graphics chip repeats a fixed calculation whose answers must match the first run, and part of its memory is filled
# with a pattern and read back. Run next to the CPU test it also loads the power supply, like OCCT's power test.
function Initialize-YumGpuStressType {
    if('YumGpuStress' -as [type]){ return }
    Add-YumCompiledType -TypeName 'YumGpuStress' -Source @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text; using System.Threading;
// YUMRAM's own graphics card stability test (Direct3D 11 compute, part of Windows). Each graphics chip repeats a fixed
// calculation and every answer is compared with the first one (a wrong answer = an unstable graphics card: heat,
// overclock or failing memory), and part of the graphics memory is filled with a pattern and read back.
public static class YumGpuStress {
    public sealed class Gpu {
        public string Name = ""; public long VramMB; public long TestedMB; public long Rounds; public long Errors; public long VramErrors; public long VramPasses;
        public string Problem = ""; public volatile bool Done;
    }
    public sealed class Run { public volatile bool Cancel; public List<Gpu> Gpus = new List<Gpu>(); public volatile bool AllDone; public string Problem = ""; }
    // Tests only: make every Nth answer, or the memory read-back, wrong - proves that errors are caught and counted.
    public static int TestFaultEvery; public static bool TestVramFault; public static int TestFailAfter;   // TestFailAfter: act like a driver reset after N rounds

    [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid riid, out IntPtr factory);
    [DllImport("d3d11.dll")] static extern int D3D11CreateDevice(IntPtr adapter, int driverType, IntPtr software, uint flags, int[] levels, uint numLevels, uint sdkVersion, out IntPtr device, out int level, out IntPtr context);
    [DllImport("d3dcompiler_47.dll", CharSet = CharSet.Ansi)] static extern int D3DCompile(byte[] src, UIntPtr size, string name, IntPtr defines, IntPtr include, string entry, string target, uint flags1, uint flags2, out IntPtr code, out IntPtr errors);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint FRelease(IntPtr self);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FEnumAdapters1(IntPtr self, uint i, out IntPtr adapter);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FGetDesc1(IntPtr self, IntPtr desc);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate IntPtr FBlobPtr(IntPtr self);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate UIntPtr FBlobSize(IntPtr self);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FCreateBuffer(IntPtr self, ref BufferDesc desc, IntPtr init, out IntPtr buffer);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FCreateUav(IntPtr self, IntPtr resource, IntPtr desc, out IntPtr uav);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FCreateCs(IntPtr self, IntPtr code, UIntPtr size, IntPtr linkage, out IntPtr shader);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int FMap(IntPtr self, IntPtr resource, uint sub, int mapType, uint flags, out MappedSub mapped);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FUnmap(IntPtr self, IntPtr resource, uint sub);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FDispatch(IntPtr self, uint x, uint y, uint z);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FCopy(IntPtr self, IntPtr dst, IntPtr src);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FSetUavs(IntPtr self, uint start, uint count, IntPtr[] uavs, IntPtr counts);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FSetCs(IntPtr self, IntPtr shader, IntPtr insts, uint n);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FSetCbs(IntPtr self, uint start, uint count, IntPtr[] buffers);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void FUpdate(IntPtr self, IntPtr dst, uint sub, IntPtr box, IntPtr data, uint rowPitch, uint depthPitch);

    [StructLayout(LayoutKind.Sequential)] struct BufferDesc { public uint ByteWidth; public int Usage; public uint BindFlags; public uint CpuAccess; public uint Misc; public uint Stride; }
    [StructLayout(LayoutKind.Sequential)] struct MappedSub { public IntPtr Data; public uint RowPitch; public uint DepthPitch; }

    // Vtable slots (d3d11.h / dxgi.h, fixed by the COM ABI).
    const int Release = 2, EnumAdapters1 = 12, GetDesc1 = 10, BlobPtr = 3, BlobSize = 4;
    const int DevCreateBuffer = 3, DevCreateUav = 8, DevCreateCs = 18;
    const int CtxMap = 14, CtxUnmap = 15, CtxDispatch = 41, CtxCopy = 47, CtxUpdate = 48, CtxSetUavs = 68, CtxSetCs = 69, CtxSetCbs = 71;

    static T Fn<T>(IntPtr obj, int slot) where T : class { return (T)(object)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(Marshal.ReadIntPtr(obj), slot * IntPtr.Size), typeof(T)); }
    static void Rel(IntPtr p) { if (p != IntPtr.Zero) Fn<FRelease>(p, Release)(p); }
    static void Ok(int hr, string what) { if (hr < 0) throw new Exception(what + " failed (0x" + hr.ToString("X8") + ")"); }

    const string Shader = @"
RWStructuredBuffer<uint> outb : register(u0);
RWStructuredBuffer<uint> vram : register(u1);
RWStructuredBuffer<uint> errb : register(u2);
cbuffer P : register(b0) { uint seed; uint count; uint threads; uint loops; };
[numthreads(256,1,1)] void load(uint3 id : SV_DispatchThreadID) {
    uint h = id.x * 2654435761u ^ 0x9E3779B9u; float f = (float)(id.x & 1023) * 0.001f + 1.0f; float g = 0.5f;
    [loop] for (uint i = 0; i < loops; i++) {
        h ^= h << 13; h ^= h >> 17; h ^= h << 5;
        f = mad(f, 1.0000001f, (float)(h & 255) * 0.000001f); g = mad(g, f, 0.25f); g = frac(g);
        f = frac(f) + 1.0f;
    }
    outb[id.x] = h ^ asuint(f) ^ asuint(g);
}
[numthreads(256,1,1)] void fill(uint3 id : SV_DispatchThreadID) {
    [loop] for (uint i = id.x; i < count; i += threads) vram[i] = (i * 2654435761u) ^ seed;
}
[numthreads(256,1,1)] void check(uint3 id : SV_DispatchThreadID) {
    uint bad = 0;
    [loop] for (uint i = id.x; i < count; i += threads) if (vram[i] != ((i * 2654435761u) ^ seed)) bad++;
    if (bad) InterlockedAdd(errb[0], bad);
}";

    static IntPtr Compile(string entry) {
        IntPtr code, err; byte[] src = Encoding.ASCII.GetBytes(Shader);
        int hr = D3DCompile(src, (UIntPtr)src.Length, "yumram", IntPtr.Zero, IntPtr.Zero, entry, "cs_5_0", 0, 0, out code, out err);
        if (hr < 0) { string msg = err != IntPtr.Zero ? Marshal.PtrToStringAnsi(Fn<FBlobPtr>(err, BlobPtr)(err)) : ""; Rel(err); throw new Exception("shader: " + msg); }
        Rel(err); return code;
    }

    // Hardware graphics chips (not Windows' software renderer): name, dedicated memory MB, adapter pointer.
    static List<KeyValuePair<IntPtr, Gpu>> Adapters() {
        var list = new List<KeyValuePair<IntPtr, Gpu>>();
        Guid iid = new Guid("770aae78-f26f-4dba-a829-253c83d1b387"); IntPtr fac;
        Ok(CreateDXGIFactory1(ref iid, out fac), "DXGI");
        IntPtr desc = Marshal.AllocHGlobal(512);
        try {
            for (uint i = 0; i < 16; i++) {
                IntPtr ad; if (Fn<FEnumAdapters1>(fac, EnumAdapters1)(fac, i, out ad) < 0) break;
                if (Fn<FGetDesc1>(ad, GetDesc1)(ad, desc) < 0) { Rel(ad); continue; }
                string name = Marshal.PtrToStringUni(desc); long ded = Marshal.ReadIntPtr(desc, 272).ToInt64(); int flags = Marshal.ReadInt32(desc, 304);
                if ((flags & 2) != 0 || name.IndexOf("Basic Render", StringComparison.OrdinalIgnoreCase) >= 0) { Rel(ad); continue; }
                list.Add(new KeyValuePair<IntPtr, Gpu>(ad, new Gpu { Name = name.Trim(), VramMB = ded / (1024 * 1024) }));
            }
        } finally { Marshal.FreeHGlobal(desc); Rel(fac); }
        return list;
    }

    public static Run Start(int seconds, int vramPercent) {
        var run = new Run();
        List<KeyValuePair<IntPtr, Gpu>> ads;
        try { ads = Adapters(); } catch (Exception e) { run.Problem = e.Message; run.AllDone = true; return run; }
        if (ads.Count == 0) { run.Problem = "no graphics chip that Direct3D 11 can test"; run.AllDone = true; return run; }
        int left = ads.Count;
        foreach (var kv in ads) {
            var ad = kv.Key; var g = kv.Value; run.Gpus.Add(g);
            var th = new Thread(() => {
                try { Test(run, ad, g, seconds, vramPercent); } catch (Exception e) { g.Problem = e.Message; }
                finally { Rel(ad); g.Done = true; if (Interlocked.Decrement(ref left) == 0) run.AllDone = true; }
            });
            th.IsBackground = true; th.Start();
        }
        return run;
    }

    static void Test(Run run, IntPtr adapter, Gpu g, int seconds, int vramPercent) {
        IntPtr dev = IntPtr.Zero, ctx = IntPtr.Zero, csLoad = IntPtr.Zero, csFill = IntPtr.Zero, csCheck = IntPtr.Zero;
        IntPtr outB = IntPtr.Zero, outU = IntPtr.Zero, outS = IntPtr.Zero, vB = IntPtr.Zero, vU = IntPtr.Zero, eB = IntPtr.Zero, eU = IntPtr.Zero, eS = IntPtr.Zero, cB = IntPtr.Zero;
        IntPtr pCode = IntPtr.Zero; GCHandle pin = default(GCHandle);
        try {
            int level; Ok(D3D11CreateDevice(adapter, 0, IntPtr.Zero, 0, new[] { 0xb000 }, 1, 7, out dev, out level, out ctx), "Direct3D 11 device");
            foreach (var e in new[] { "load", "fill", "check" }) {
                IntPtr code = Compile(e); IntPtr sh;
                try { Ok(Fn<FCreateCs>(dev, DevCreateCs)(dev, Fn<FBlobPtr>(code, BlobPtr)(code), Fn<FBlobSize>(code, BlobSize)(code), IntPtr.Zero, out sh), "compute shader"); } finally { Rel(code); }
                if (e == "load") csLoad = sh; else if (e == "fill") csFill = sh; else csCheck = sh;
            }
            const uint loadGroups = 1024, threads = loadGroups * 256;
            var sd = new BufferDesc { ByteWidth = threads * 4, Usage = 0, BindFlags = 0x80, Misc = 0x40, Stride = 4 };
            Ok(Fn<FCreateBuffer>(dev, DevCreateBuffer)(dev, ref sd, IntPtr.Zero, out outB), "buffer");
            Ok(Fn<FCreateUav>(dev, DevCreateUav)(dev, outB, IntPtr.Zero, out outU), "view");
            var rd = new BufferDesc { ByteWidth = threads * 4, Usage = 3, CpuAccess = 0x20000 };
            Ok(Fn<FCreateBuffer>(dev, DevCreateBuffer)(dev, ref rd, IntPtr.Zero, out outS), "read-back buffer");
            var ed = new BufferDesc { ByteWidth = 16, Usage = 0, BindFlags = 0x80, Misc = 0x40, Stride = 4 };
            Ok(Fn<FCreateBuffer>(dev, DevCreateBuffer)(dev, ref ed, IntPtr.Zero, out eB), "buffer");
            Ok(Fn<FCreateUav>(dev, DevCreateUav)(dev, eB, IntPtr.Zero, out eU), "view");
            var es = new BufferDesc { ByteWidth = 16, Usage = 3, CpuAccess = 0x20000 };
            Ok(Fn<FCreateBuffer>(dev, DevCreateBuffer)(dev, ref es, IntPtr.Zero, out eS), "read-back buffer");
            var cd = new BufferDesc { ByteWidth = 16, Usage = 0, BindFlags = 0x4 };
            Ok(Fn<FCreateBuffer>(dev, DevCreateBuffer)(dev, ref cd, IntPtr.Zero, out cB), "constant buffer");
            // Graphics memory to test: a share of the card's own memory, at most 1 GB (Direct3D 11's limit for one buffer
            // is a quarter of it), in whole MB; at least 64 MB.
            long mb = Math.Max(64, Math.Min(1024, g.VramMB * Math.Max(1, Math.Min(25, vramPercent)) / 100));
            for (; mb >= 64; mb /= 2) {
                var vd = new BufferDesc { ByteWidth = (uint)(mb * 1024 * 1024), Usage = 0, BindFlags = 0x80, Misc = 0x40, Stride = 4 };
                if (Fn<FCreateBuffer>(dev, DevCreateBuffer)(dev, ref vd, IntPtr.Zero, out vB) >= 0) break;
                vB = IntPtr.Zero;
            }
            if (vB != IntPtr.Zero) { Ok(Fn<FCreateUav>(dev, DevCreateUav)(dev, vB, IntPtr.Zero, out vU), "view"); g.TestedMB = mb; }
            uint count = (uint)(g.TestedMB * 1024 * 1024 / 4);
            var setUavs = Fn<FSetUavs>(ctx, CtxSetUavs); var setCs = Fn<FSetCs>(ctx, CtxSetCs); var dispatch = Fn<FDispatch>(ctx, CtxDispatch);
            var copy = Fn<FCopy>(ctx, CtxCopy); var map = Fn<FMap>(ctx, CtxMap); var unmap = Fn<FUnmap>(ctx, CtxUnmap); var update = Fn<FUpdate>(ctx, CtxUpdate);
            setUavs(ctx, 0, 3, new[] { outU, vU, eU }, IntPtr.Zero);
            Fn<FSetCbs>(ctx, CtxSetCbs)(ctx, 0, 1, new[] { cB });
            uint[] cbuf = new uint[4]; pin = GCHandle.Alloc(cbuf, GCHandleType.Pinned);
            uint[] reference = null, now = new uint[threads];
            // Work per dispatch: start small, grow until one call takes about 40 ms (well under Windows' 2-second limit).
            uint loops = 256; DateTime end = DateTime.UtcNow.AddSeconds(seconds); uint pass = 0;
            while (!run.Cancel && DateTime.UtcNow < end) {
                cbuf[0] = pass; cbuf[1] = count; cbuf[2] = 4096 * 256; cbuf[3] = loops;
                update(ctx, cB, 0, IntPtr.Zero, pin.AddrOfPinnedObject(), 0, 0);
                var sw = System.Diagnostics.Stopwatch.StartNew();
                for (int k = 0; k < 4 && !run.Cancel; k++) {
                    setCs(ctx, csLoad, IntPtr.Zero, 0); dispatch(ctx, loadGroups, 1, 1); copy(ctx, outS, outB);
                    MappedSub m; Ok(map(ctx, outS, 0, 1, 0, out m), "read back");
                    Marshal.Copy(m.Data, (int[])(object)now, 0, (int)threads); unmap(ctx, outS, 0);
                    if (TestFaultEvery > 0 && reference != null && (g.Rounds + 1) % TestFaultEvery == 0) now[0] ^= 1u;
                    if (reference == null || reference.Length == 0) { reference = (uint[])now.Clone(); }
                    else { long bad = 0; for (int i = 0; i < now.Length; i++) if (now[i] != reference[i]) bad++; if (bad > 0) Interlocked.Add(ref g.Errors, bad); }
                    Interlocked.Increment(ref g.Rounds);
                    if (TestFailAfter > 0 && g.Rounds >= TestFailAfter) throw new Exception("read back failed (0x887A0005)");
                }
                double ms = sw.Elapsed.TotalMilliseconds / 4;
                if (ms < 40 && loops < (1u << 20)) { loops *= 2; reference = null; continue; }   // a new amount of work needs a new reference answer
                if (vB != IntPtr.Zero && !run.Cancel) {
                    uint[] zero = new uint[4]; GCHandle zp = GCHandle.Alloc(zero, GCHandleType.Pinned);
                    try { update(ctx, eB, 0, IntPtr.Zero, zp.AddrOfPinnedObject(), 0, 0); } finally { zp.Free(); }
                    setCs(ctx, csFill, IntPtr.Zero, 0); dispatch(ctx, 4096, 1, 1);
                    if (TestVramFault) { cbuf[0] = pass + 1; update(ctx, cB, 0, IntPtr.Zero, pin.AddrOfPinnedObject(), 0, 0); }
                    setCs(ctx, csCheck, IntPtr.Zero, 0); dispatch(ctx, 4096, 1, 1);
                    copy(ctx, eS, eB); MappedSub m; Ok(map(ctx, eS, 0, 1, 0, out m), "read back");
                    long bad = (uint)Marshal.ReadInt32(m.Data); unmap(ctx, eS, 0);
                    if (bad > 0) Interlocked.Add(ref g.VramErrors, bad);
                    Interlocked.Increment(ref g.VramPasses);
                }
                pass++;
            }
        } finally {
            if (pin.IsAllocated) pin.Free();
            if (ctx != IntPtr.Zero) { try { Fn<FSetUavs>(ctx, CtxSetUavs)(ctx, 0, 3, new IntPtr[3], IntPtr.Zero); Fn<FSetCs>(ctx, CtxSetCs)(ctx, IntPtr.Zero, IntPtr.Zero, 0); } catch { } }
            foreach (var p in new[] { outU, outB, outS, vU, vB, eU, eB, eS, cB, csLoad, csFill, csCheck, ctx, dev }) Rel(p);
        }
    }
}
'@
}

function Get-YumStabilityPlan {
    # The three lengths offered: CPU + graphics card at full load, then RAM patterns.
    param([int]$Minutes=2)
    switch($Minutes){
        15 { return [pscustomobject]@{Minutes=15;CpuSeconds=720;RamPasses=3;RamSeconds=180;Label='15 minutes'} }
        60 { return [pscustomobject]@{Minutes=60;CpuSeconds=2880;RamPasses=3;RamSeconds=720;Label='1 hour'} }
        default { return [pscustomobject]@{Minutes=2;CpuSeconds=60;RamPasses=3;RamSeconds=0;Label='2 minutes'} }
    }
}

function Invoke-YumStabilityTest {
    # Returns rows like Get-YumSpeedReport. $Progress: Step / Done / Total (seconds) / Cancel.
    # -Minutes 2 / 15 / 60 picks a length (Get-YumStabilityPlan); -GpuSeconds 0 leaves the graphics card out.
    param($Progress=$null,[int]$CpuSeconds=60,[int]$RamPasses=3,[int]$RamSeconds=0,[int]$GpuSeconds=-1,[int]$Minutes=0)
    if($Minutes -gt 0){ $plan=Get-YumStabilityPlan -Minutes $Minutes; $CpuSeconds=$plan.CpuSeconds; $RamPasses=$plan.RamPasses; $RamSeconds=$plan.RamSeconds }
    if($GpuSeconds -lt 0){ $GpuSeconds=$CpuSeconds }
    Initialize-YumStressType
    $threads=[Environment]::ProcessorCount
    $freeMB=0; try{ $freeMB=[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024) }catch{}
    $ramMB=[int][math]::Max(256,[math]::Min(2048,[math]::Floor($freeMB*0.25/256)*256))
    $run=New-Object YumStress+Run
    $temps=New-Object System.Collections.Generic.List[double]; $mhz=New-Object System.Collections.Generic.List[double]
    $base=0.0; try{ $c0=Get-YumLiveCpu; if($c0){ $base=[double]$c0.BaseMHz } }catch{}
    $sample={ try{ $c=Get-YumLiveCpu; if($c -and [double]$c.MHz -gt 0){ $mhz.Add([double]$c.MHz) } }catch{}; try{ $tp=Get-YumLiveTemps; if($tp -and $null -ne $tp.CpuC){ $temps.Add([double]$tp.CpuC) } }catch{} }
    # The graphics card runs during the CPU part (both at full load = the power supply is checked too).
    $gpu=$null; $gpuProblem=''
    if($GpuSeconds -gt 0){
        try{ Initialize-YumGpuStressType; $gpu=[YumGpuStress]::Start($GpuSeconds,25); if([string]$gpu.Problem){ $gpuProblem=[string]$gpu.Problem } }
        catch{ $gpuProblem=$_.Exception.Message; try{ Write-YumLogException -Context 'Graphics card test could not start' -Exception $_.Exception }catch{} }
    }
    $gpuOn=($null -ne $gpu -and @($gpu.Gpus).Count -gt 0)
    if($null -ne $Progress){ $Progress.Total=$CpuSeconds+[math]::Max(40,$RamSeconds+20); $Progress.Done=0; $Progress.Step=$(if($gpuOn){'CPU ({0} threads) and graphics card at full load' -f $threads}else{'CPU: {0} threads at full load' -f $threads}) }
    $sw=[Diagnostics.Stopwatch]::StartNew()
    [YumStress]::StartCpu($run,$CpuSeconds,$threads)
    while(-not $run.CpuDone){ Start-Sleep -Milliseconds 1500; & $sample; if($null -ne $Progress){ $Progress.Done=[int]$sw.Elapsed.TotalSeconds; if($Progress['Cancel']){ $run.Cancel=$true; if($gpu){ $gpu.Cancel=$true } } } }
    $cpuRan=[int][math]::Round($sw.Elapsed.TotalSeconds)
    if($gpu){
        $gpuUserStop=[bool]$run.Cancel   # Stop pressed during the processor + graphics part (not the 30 s timeout below)
        if($run.Cancel){ $gpu.Cancel=$true }
        $gw=[Diagnostics.Stopwatch]::StartNew(); while(-not $gpu.AllDone -and $gw.Elapsed.TotalSeconds -lt 30){ Start-Sleep -Milliseconds 250 }
        # QA: a chip still busy 30 s after its time (a stuck driver) is told apart from a user's Stop.
        if(-not $gpu.AllDone){ $gpuLate=@($gpu.Gpus | Where-Object { -not $_.Done } | ForEach-Object { [string]$_.Name }); $gpu.Cancel=$true }
    }
    if($null -ne $Progress){ $Progress.Step=$(if($RamSeconds -gt 0){'RAM: {0:N0} MB, patterns for {1} min' -f $ramMB,[math]::Round($RamSeconds/60)}else{'RAM: {0:N0} MB, {1} patterns' -f $ramMB,$RamPasses}) }
    [YumStress]::StartRam($run,$ramMB,$RamPasses,$RamSeconds)
    while(-not $run.RamDone){ Start-Sleep -Milliseconds 1000; if($null -ne $Progress){ $Progress.Done=[int]$sw.Elapsed.TotalSeconds; if($Progress['Cancel']){ $run.Cancel=$true } } }
    $cpuErr=[int64]$run.CpuErrors; $ramErr=[int64]$run.RamErrors
    if($null -eq (Get-Variable -Name gpuLate -ValueOnly -ErrorAction SilentlyContinue)){ $gpuLate=@() }
    if($null -eq (Get-Variable -Name gpuUserStop -ValueOnly -ErrorAction SilentlyContinue)){ $gpuUserStop=$false }
    $gpuErr=[int64]0; $gpuCrash=0; if($gpuOn){ foreach($x in $gpu.Gpus){ $gpuErr+=[int64]$x.Errors+[int64]$x.VramErrors; if([string]$x.Problem -and [int64]$x.Rounds -gt 0){ $gpuCrash++ } } }
    $maxT=if($temps.Count){ ($temps | Measure-Object -Maximum).Maximum }else{ $null }
    $avgM=if($mhz.Count){ ($mhz | Measure-Object -Average).Average }else{ 0 }; $minM=if($mhz.Count){ ($mhz | Measure-Object -Minimum).Minimum }else{ 0 }
    $throttle=($base -gt 0 -and $avgM -gt 0 -and $avgM -lt 0.8*$base)
    $hot=($null -ne $maxT -and $maxT -ge 95)
    $rows=@()
    $ramAllocationFailed=[bool]$run.RamAllocationFailed
    $ramCompleted=([int64]$run.RamMB -gt 0 -and -not $ramAllocationFailed -and -not $run.Cancel)
    $hasErrors=($cpuErr -gt 0 -or $ramErr -gt 0 -or $gpuErr -gt 0 -or $gpuCrash -gt 0)
    $notCancelled=(-not $run.Cancel)
    $ok=($notCancelled -and -not $hasErrors -and $ramCompleted)
    $len=if($cpuRan -ge 120){'{0:N0} min' -f ($cpuRan/60)}else{'{0} s' -f $cpuRan}
    $what=if($ramAllocationFailed){
        '{0:N0} CPU checks on {1} threads in {2}  •  RAM test could not allocate {3:N0} MB' -f [int64]$run.Iterations,$threads,$len,$ramMB
    }else{
        if($run.Cancel -and [int64]$run.RamPasses -eq 0){ '{0:N0} CPU checks on {1} threads in {2}  •  RAM not tested (stopped)' -f [int64]$run.Iterations,$threads,$len }
        else{ '{0:N0} CPU checks on {1} threads in {2}  •  {3:N0} MB of RAM x {4} patterns' -f [int64]$run.Iterations,$threads,$len,[int64]$run.RamMB,[int64]$run.RamPasses }
    }
    $errs={ $p=@(('CPU {0:N0}' -f $cpuErr),('RAM {0:N0}' -f $ramErr)); if($gpuOn){ $p+='graphics card {0:N0}' -f $gpuErr }; if($gpuCrash){ $p+='graphics driver stopped responding' }; $p -join ', ' }
    $name=if($run.Cancel -and $hasErrors){'Stability test stopped; errors were detected ({0})' -f (& $errs)}elseif($run.Cancel){'Stability test: stopped'}elseif($ramAllocationFailed -and $hasErrors){'Stability test incomplete; errors were detected ({0})' -f (& $errs)}elseif($ramAllocationFailed){'Stability test incomplete: not enough memory to test RAM'}elseif($ok){'Stability test passed: no errors'}else{'Stability test FOUND ERRORS: {0}' -f (& $errs)}
    $adv=if($run.Cancel -and $hasErrors){'The test was stopped before it finished, but YUMRAM had already detected errors ({0}). Do not ignore them; check cooling and CPU or graphics card tuning, then rerun the complete test.' -f (& $errs)}elseif($run.Cancel){'The test was stopped before it finished. Run it again when the PC is idle.'}elseif($ramAllocationFailed -and $hasErrors){'Windows could not allocate enough memory to complete the RAM test. YUMRAM also detected errors ({0}); do not ignore them. Check cooling and CPU tuning, then close some programs and rerun the test.' -f (& $errs)}elseif($ramAllocationFailed){'Windows could not allocate enough memory for the RAM test, so that part did not run. The CPU checks reported no calculation errors, but RAM itself was not tested; this is not evidence of faulty RAM. Close some programs and try again.'}elseif($ok){$(if($CpuSeconds -lt 600){'Every calculation gave the right answer and every RAM pattern read back correctly. For a more thorough check (after an overclock, a RAM upgrade or crashes that only come after a while), run the 15-minute or 1-hour test.'}else{'Every calculation gave the right answer and every RAM pattern read back correctly for the whole test, with the processor and graphics card at full load together.'})}elseif($cpuErr -gt 0){'The processor gave wrong answers under full load. That makes games and programs crash. Usual causes: too hot (clean the fans, use a laptop stand), an overclock or undervolt (go back to default in the BIOS or the tuning app), or failing hardware.'}elseif($ramErr -gt 0){'RAM returned wrong values. That causes crashes, blue screens and damaged files. If a RAM overclock / XMP is on, try without it and run the test again; Windows Memory Diagnostic (search for it in Start) tests the RAM outside Windows. If errors stay, replace the faulty stick.'}elseif($gpuErr -gt 0 -or $gpuCrash){'The graphics card failed under full load - see its line below.'}else{'The stability test could not complete. Close some programs and try again.'}
    $state=if($hasErrors){'Bad'}elseif($run.Cancel){'Info'}elseif($ramAllocationFailed){'Info'}elseif($ok){'Good'}else{'Bad'}
    $stateText=if($run.Cancel -and $hasErrors){'Stopped with errors'}elseif($run.Cancel){'Stopped'}elseif($ramAllocationFailed -and $hasErrors){'Errors; RAM incomplete'}elseif($ramAllocationFailed){'Not tested'}elseif($ok){'Stable'}else{'Errors'}
    $rows+=[pscustomobject]@{Name=$name;Text=$what;Advice=$adv;State=$state;StateText=$stateText;Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
    if($gpuOn){
        foreach($x in $gpu.Gpus){
            $bad=([int64]$x.Errors+[int64]$x.VramErrors)
            $vr=if([int64]$x.TestedMB -gt 0){'{0:N0} MB of graphics memory x {1:N0} patterns ({2:N0} wrong)' -f [int64]$x.TestedMB,[int64]$x.VramPasses,[int64]$x.VramErrors}else{'graphics memory not tested'}
            # QA #44: the chip stopped working part-way (a driver reset - DXGI_ERROR_DEVICE_REMOVED): a failure, never "stable".
            if([string]$x.Problem -and [int64]$x.Rounds -gt 0){
                $rows+=[pscustomobject]@{Name=('Graphics card FAILED: {0}' -f $x.Name);Text=('The graphics driver stopped responding during the test ({0})  •  {1:N0} checked rounds before that ({2:N0} wrong)' -f [string]$x.Problem,[int64]$x.Rounds,[int64]$x.Errors);Advice='The graphics card stopped working under full load and Windows had to restart its driver - the same thing that makes games freeze or crash with "display driver stopped responding". Usual causes: too hot (clean the fans), a graphics card overclock or undervolt (reset it in the tuning app), a weak or failing power supply, or failing hardware. Update the graphics driver (Updates page) and run the test again.';State='Bad';StateText='Failed';Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
            } elseif([string]$x.Problem -and [int64]$x.Rounds -eq 0){
                $rows+=[pscustomobject]@{Name=('Graphics card: {0} - not tested' -f $x.Name);Text=[string]$x.Problem;Advice='Direct3D could not run the test on this graphics chip. Update its driver (Updates page) and try again.';State='Info';StateText='Not tested';Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
            } else {
                $late=($bad -eq 0 -and @($gpuLate) -contains [string]$x.Name)
                if($late){
                    $rows+=[pscustomobject]@{Name=('Graphics card did not finish in time: {0}' -f $x.Name);Text=('{0:N0} checked rounds of calculations ({1:N0} wrong) before that  •  {2}' -f [int64]$x.Rounds,[int64]$x.Errors,$vr);Advice='The graphics card was still busy 30 seconds after its part of the test should have ended - its driver may be stuck. Restart the PC, update the graphics driver (Updates page) and run the test again.';State='Info';StateText='Not finished';Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
                    continue
                }
                $cut=([bool]$gpuUserStop -and $bad -eq 0)   # Stop pressed before the graphics part ended (a Stop in the RAM part, or another chip overrunning, leaves it "stable")
                $rows+=[pscustomobject]@{Name=$(if($bad -gt 0){'Graphics card FOUND ERRORS: {0}' -f $x.Name}elseif($cut){'Graphics card: no errors so far (stopped): {0}' -f $x.Name}else{'Graphics card stable: {0}' -f $x.Name});Text=('{0:N0} checked rounds of calculations ({1:N0} wrong)  •  {2}' -f [int64]$x.Rounds,[int64]$x.Errors,$vr);Advice=$(if($bad -gt 0){'The graphics card gave wrong answers or its memory read back wrong values under full load. That causes game crashes, driver resets ("display driver stopped responding") and graphics glitches. Usual causes: too hot (clean the fans), a graphics card overclock (reset it in the tuning app), or failing hardware. Update the driver and run the test again.'}else{'Every calculation matched and every graphics memory pattern read back correctly while the card was at full load.'});State=$(if($bad -gt 0){'Bad'}elseif($cut){'Info'}else{'Good'});StateText=$(if($bad -gt 0){'Errors'}elseif($cut){'Stopped'}else{'Stable'});Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
            }
        }
    } elseif($GpuSeconds -gt 0){
        $rows+=[pscustomobject]@{Name='Graphics card: not tested';Text=$(if($gpuProblem){$gpuProblem}else{'no graphics chip Direct3D 11 can test'});Advice='The CPU and RAM were tested. The graphics card part needs Direct3D 11, which every graphics card of the last ten years has - updating the graphics driver (Updates page) usually fixes this.';State='Info';StateText='Not tested';Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
    }
    if($mhz.Count -or $null -ne $maxT){
        $clock=if($avgM -gt 0){'{0:N1} GHz average (lowest {1:N1})' -f ($avgM/1000),($minM/1000)}else{'clock not readable'}
        $rows+=[pscustomobject]@{Name=('Under full load: {0}{1}' -f $clock,$(if($null -ne $maxT){', hottest {0:N0} °C' -f $maxT}else{''}));Text=$(if($throttle){'The processor slowed down under load - it is throttling (heat or power limits).'}elseif($hot){'Very hot under load.'}else{'Clock speed held up and temperatures stayed in range.'});Advice='Laptops usually run 80-95 °C under full load; above 95 °C, or a clock that drops far below the base speed, means the cooling cannot keep up: clean the vents and fans, raise the back of the laptop, keep it on a hard surface, and plug in the charger. The temperature is what Windows reports (thermal zone); the hottest single core can be a little higher.';State=$(if($throttle -or $hot){'Warning'}else{'Good'});StateText=$(if($throttle){'Throttling'}elseif($hot){'Hot'}else{'OK'});Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
    }
    return [pscustomobject]@{Items=$rows;Ok=$ok;CpuErrors=$cpuErr;RamErrors=$ramErr;GpuErrors=$gpuErr;GpuFailed=$gpuCrash;GpuTested=$gpuOn;RamTestCompleted=$ramCompleted;RamAllocationFailed=$ramAllocationFailed;MaxTemp=$maxT;AvgMHz=$avgM}
}
