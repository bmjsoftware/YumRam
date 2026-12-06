#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.24.0 (user: "should show RAM latency, same with CPU and GPU"; "incorporate OCCT"). A short, read-only speed and
# latency test like AIDA64's cache & memory latency: a random pointer chase through buffers of growing size gives the
# time one dependent read takes from the CPU's L1, L2 and L3 caches and from RAM. RAM type, speed and channels come from
# Windows; the graphics card's PCIe link from nvidia-smi when there is an NVIDIA card. OCCT (free for personal use,
# not open source, so not bundled) is found or offered for real stress tests.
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

function Find-YumOcct {
    # OCCT's program file, if it is installed (winget / installer / portable in Downloads).
    $c=@(); foreach($b in @("$env:ProgramFiles\OCCT","${env:ProgramFiles(x86)}\OCCT","$env:LOCALAPPDATA\Programs\OCCT","$env:LOCALAPPDATA\Microsoft\WinGet\Links")){ if($b -and (Test-Path -LiteralPath $b)){ $c+=@(Get-ChildItem -LiteralPath $b -Filter 'OCCT*.exe' -File -ErrorAction SilentlyContinue) } }
    try{ $c+=@(Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\OCBase.OCCT*" -Filter 'OCCT*.exe' -File -Recurse -ErrorAction SilentlyContinue) }catch{}
    try{ $c+=@(Get-ChildItem -LiteralPath (Join-Path $env:USERPROFILE 'Downloads') -Filter 'OCCT*.exe' -File -ErrorAction SilentlyContinue) }catch{}
    $f=$c | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if($f){ return $f.FullName }; return ''
}

function Get-YumSpeedReport {
    # ~6-10 s. Returns health-style rows: @{Name;Text;Advice;State;StateText;Area;Page;ActionText;Count}.
    param($Progress=$null)
    $rows=@()
    $step={ param([string]$s) if($null -ne $Progress){ $Progress.Step=$s; $Progress.Done=[int]$Progress.Done+1 } }
    if($null -ne $Progress){ $Progress.Total=6 }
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
    & $step 'OCCT'
    $occt=Find-YumOcct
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

    # 5.27.0: YUMRAM's own stability test (about 2 minutes), then OCCT for longer runs.
    $rows+=[pscustomobject]@{Name='Stability test: not run yet';Text='About 2 minutes: CPU at full load with every answer checked, RAM patterns, temperature and clock speed';Advice='Finds the errors and overheating that make games crash or the PC freeze - the way Prime95, OCCT and MemTest check a PC, built into YUMRAM. The PC is busy (fans loud) while it runs; save your work first.';State='Info';StateText='Not run';Area='Speed';Page='stability';ActionText='Run stability test ›';Count=0}
    # Stress test (OCCT)
    if($occt){
        $rows+=[pscustomobject]@{Name='Longer stress test: OCCT is installed';Text=$occt;Advice='OCCT tests CPU, RAM, graphics card and power supply under full load and finds errors and overheating that normal use hides - the tool overclockers use to check a PC is stable. Close your work first; watch the temperatures.';State='Info';StateText='Ready';Area='Speed';Page=('run:'+$occt);ActionText='Open OCCT ›';Count=0}
    } else {
        $rows+=[pscustomobject]@{Name='Longer stress test: OCCT (optional, free)';Text='Checks CPU, RAM, graphics card and power supply under full load';Advice='OCCT is free for personal use (not open source, so YUMRAM does not include it). It finds errors and overheating that normal use hides - useful after a RAM upgrade, an overclock, or random crashes. The button installs it with winget from the official source.';State='Info';StateText='Optional';Area='Speed';Page='winget:OCBase.OCCT.Personal';ActionText='Install OCCT ›';Count=0}
    }
    & $step 'done'
    return [pscustomobject]@{Items=$rows;Checked=(Get-Date);RamNs=$ram;L1=$l1;L2=$l2;L3=$l3;Memory=$mem;Gpus=$gpus;Occt=$occt}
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
    public static void StartRam(Run r, int mb, int passes) {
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
                for (int p = 0; p < passes && !r.Cancel; p++) {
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

function Invoke-YumStabilityTest {
    # Returns rows like Get-YumSpeedReport. $Progress: Step / Done / Total (seconds) / Cancel.
    param($Progress=$null,[int]$CpuSeconds=60,[int]$RamPasses=3)
    Initialize-YumStressType
    $threads=[Environment]::ProcessorCount
    $freeMB=0; try{ $freeMB=[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024) }catch{}
    $ramMB=[int][math]::Max(256,[math]::Min(2048,[math]::Floor($freeMB*0.25/256)*256))
    $run=New-Object YumStress+Run
    $temps=New-Object System.Collections.Generic.List[double]; $mhz=New-Object System.Collections.Generic.List[double]
    $base=0.0; try{ $c0=Get-YumLiveCpu; if($c0){ $base=[double]$c0.BaseMHz } }catch{}
    $sample={ try{ $c=Get-YumLiveCpu; if($c -and [double]$c.MHz -gt 0){ $mhz.Add([double]$c.MHz) } }catch{}; try{ $tp=Get-YumLiveTemps; if($tp -and $null -ne $tp.CpuC){ $temps.Add([double]$tp.CpuC) } }catch{} }
    if($null -ne $Progress){ $Progress.Total=$CpuSeconds+40; $Progress.Done=0; $Progress.Step=('CPU: {0} threads at full load' -f $threads) }
    $sw=[Diagnostics.Stopwatch]::StartNew()
    [YumStress]::StartCpu($run,$CpuSeconds,$threads)
    while(-not $run.CpuDone){ Start-Sleep -Milliseconds 1500; & $sample; if($null -ne $Progress){ $Progress.Done=[int]$sw.Elapsed.TotalSeconds; if($Progress['Cancel']){ $run.Cancel=$true } } }
    if($null -ne $Progress){ $Progress.Step=('RAM: {0:N0} MB, {1} patterns' -f $ramMB,$RamPasses) }
    [YumStress]::StartRam($run,$ramMB,$RamPasses)
    while(-not $run.RamDone){ Start-Sleep -Milliseconds 1000; if($null -ne $Progress){ $Progress.Done=[int]$sw.Elapsed.TotalSeconds; if($Progress['Cancel']){ $run.Cancel=$true } } }
    $cpuErr=[int64]$run.CpuErrors; $ramErr=[int64]$run.RamErrors
    $maxT=if($temps.Count){ ($temps | Measure-Object -Maximum).Maximum }else{ $null }
    $avgM=if($mhz.Count){ ($mhz | Measure-Object -Average).Average }else{ 0 }; $minM=if($mhz.Count){ ($mhz | Measure-Object -Minimum).Minimum }else{ 0 }
    $throttle=($base -gt 0 -and $avgM -gt 0 -and $avgM -lt 0.8*$base)
    $hot=($null -ne $maxT -and $maxT -ge 95)
    $rows=@()
    $ramAllocationFailed=[bool]$run.RamAllocationFailed
    $ramCompleted=([int64]$run.RamMB -gt 0 -and -not $ramAllocationFailed -and -not $run.Cancel)
    $hasErrors=($cpuErr -gt 0 -or $ramErr -gt 0)
    $notCancelled=(-not $run.Cancel)
    $ok=($notCancelled -and -not $hasErrors -and $ramCompleted)
    $what=if($ramAllocationFailed){
        '{0:N0} CPU checks on {1} threads in {2} s  •  RAM test could not allocate {3:N0} MB' -f [int64]$run.Iterations,$threads,$CpuSeconds,$ramMB
    }else{
        '{0:N0} CPU checks on {1} threads in {2} s  •  {3:N0} MB of RAM x {4} patterns' -f [int64]$run.Iterations,$threads,$CpuSeconds,[int64]$run.RamMB,[int64]$run.RamPasses
    }
    $name=if($run.Cancel -and $hasErrors){'Stability test stopped; calculation errors were detected (CPU {0}, RAM {1})' -f $cpuErr,$ramErr}elseif($run.Cancel){'Stability test: stopped'}elseif($ramAllocationFailed -and $hasErrors){'Stability test incomplete; calculation errors were detected (CPU {0}, RAM {1})' -f $cpuErr,$ramErr}elseif($ramAllocationFailed){'Stability test incomplete: not enough memory to test RAM'}elseif($ok){'Stability test passed: no errors'}else{'Stability test FOUND ERRORS: {0} CPU, {1} RAM' -f $cpuErr,$ramErr}
    $adv=if($run.Cancel -and $hasErrors){'The test was stopped before it finished, but YUMRAM had already detected {0} CPU calculation error(s) and {1} RAM error(s). Do not ignore those reported errors; check cooling and CPU tuning, then rerun the complete test.' -f $cpuErr,$ramErr}elseif($run.Cancel){'The test was stopped before it finished. Run it again when the PC is idle.'}elseif($ramAllocationFailed -and $hasErrors){'Windows could not allocate enough memory to complete the RAM test. YUMRAM also detected {0} CPU calculation error(s) and {1} RAM error(s); do not ignore those reported errors. Check cooling and CPU tuning, then close some programs and rerun the RAM test.' -f $cpuErr,$ramErr}elseif($ramAllocationFailed){'Windows could not allocate enough memory for the RAM test, so that part did not run. The CPU checks reported no calculation errors, but RAM itself was not tested; this is not evidence of faulty RAM. Close some programs and try again.'}elseif($ok){'Every calculation gave the right answer and every RAM pattern read back correctly. For a much longer check (an hour or more, the graphics card, the power supply) use OCCT.'}elseif($cpuErr -gt 0){'The processor gave wrong answers under full load. That makes games and programs crash. Usual causes: too hot (clean the fans, use a laptop stand), an overclock or undervolt (go back to default in the BIOS or the tuning app), or failing hardware.'}elseif($ramErr -gt 0){'RAM returned wrong values. That causes crashes, blue screens and damaged files. Run Windows Memory Diagnostic (search for it in Start) or MemTest86 to confirm; if a RAM overclock / XMP is on, try without it; if errors stay, replace the faulty stick.'}else{'The stability test could not complete. Close some programs and try again.'}
    $state=if($hasErrors){'Bad'}elseif($run.Cancel){'Info'}elseif($ramAllocationFailed){'Info'}elseif($ok){'Good'}else{'Bad'}
    $stateText=if($run.Cancel -and $hasErrors){'Stopped with errors'}elseif($run.Cancel){'Stopped'}elseif($ramAllocationFailed -and $hasErrors){'Errors; RAM incomplete'}elseif($ramAllocationFailed){'Not tested'}elseif($ok){'Stable'}else{'Errors'}
    $rows+=[pscustomobject]@{Name=$name;Text=$what;Advice=$adv;State=$state;StateText=$stateText;Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
    if($mhz.Count -or $null -ne $maxT){
        $clock=if($avgM -gt 0){'{0:N1} GHz average (lowest {1:N1})' -f ($avgM/1000),($minM/1000)}else{'clock not readable'}
        $rows+=[pscustomobject]@{Name=('Under full load: {0}{1}' -f $clock,$(if($null -ne $maxT){', hottest {0:N0} °C' -f $maxT}else{''}));Text=$(if($throttle){'The processor slowed down under load - it is throttling (heat or power limits).'}elseif($hot){'Very hot under load.'}else{'Clock speed held up and temperatures stayed in range.'});Advice='Laptops usually run 80-95 °C under full load; above 95 °C, or a clock that drops far below the base speed, means the cooling cannot keep up: clean the vents and fans, raise the back of the laptop, keep it on a hard surface, and plug in the charger. The temperature is what Windows reports (thermal zone); dedicated tools may show the hottest core a little higher.';State=$(if($throttle -or $hot){'Warning'}else{'Good'});StateText=$(if($throttle){'Throttling'}elseif($hot){'Hot'}else{'OK'});Area='Speed';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText=''}
    }
    return [pscustomobject]@{Items=$rows;Ok=$ok;CpuErrors=$cpuErr;RamErrors=$ramErr;RamTestCompleted=$ramCompleted;RamAllocationFailed=$ramAllocationFailed;MaxTemp=$maxT;AvgMHz=$avgM}
}
