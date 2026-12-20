#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
Memory bench, two versions side by side (5.30.0). Builds the bench's own test programs, then runs Tools\Bench-Ram.ps1
for the old and the new version in every scenario and treatment, several passes, and writes the numbers.

  powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Compare-RamVersions.ps1 -OldRoot <folder of the last release> -OutDir <folder>

  -NewRoot     the version under test (default: this repository)
  -Passes      how many passes (default 5). The first pass is warm-up and is reported apart.
  -Seconds     how long each treatment is measured (default 120)
  -Scenarios   DesktopOutOfReach, DesktopReachable, GameShort (default: the first and the last)

Each pass runs both versions; which version goes first alternates from pass to pass, so heat and drift favour
neither. "Nothing" runs the same steps in both versions without calling the engine: the difference between those two
is this machine's noise today.

Output: <OutDir>\ram-bench.json (every run, with its once-a-second series) and <OutDir>\ram-bench.md (the table).
The table gives numbers only. What counts as a pass or a fail is QA's gate, not this tool's.

THIS TRIMS REAL PROGRAMS AND FILLS MEMORY. GitHub Actions runner only, unless -OnThisPc (see Bench-Ram.ps1).
#>
param([Parameter(Mandatory)][string]$OldRoot,[string]$NewRoot='',[Parameter(Mandatory)][string]$OutDir,[int]$Passes=5,[int]$Seconds=120,
      [string[]]$Scenarios=@('DesktopOutOfReach','GameShort'),[string[]]$Treatments=@('Nothing','AutomaticNothingFiled','Automatic'),[string]$OldLabel='',[string]$NewLabel='',[switch]$OnThisPc,[switch]$BuildOnly)
$ErrorActionPreference='Stop'
if(-not $NewRoot){ $NewRoot=Split-Path -Parent $PSScriptRoot }
$Scenarios=@($Scenarios | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Treatments=@($Treatments | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if(-not $BuildOnly -and $env:GITHUB_ACTIONS -ne 'true' -and -not $OnThisPc){ throw 'The memory bench trims real programs and fills memory. It runs on a GitHub Actions runner only. Nothing was started. (On a test PC of your own: -OnThisPc, with YUMRAM closed.)' }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$OutDir=(Resolve-Path $OutDir).Path
$bin=Join-Path $OutDir 'bin'; New-Item -ItemType Directory -Path $bin -Force | Out-Null

# ---------------------------------------------------------------- the bench's own test programs (one source, four names)
$programCs=@'
using System;using System.Collections.Generic;using System.Diagnostics;using System.Globalization;using System.IO;using System.Runtime.InteropServices;using System.Text;using System.Threading;
static class P{
  [StructLayout(LayoutKind.Sequential)] class MEMORYSTATUSEX{ public uint dwLength=(uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)); public uint dwMemoryLoad; public ulong ullTotalPhys; public ulong ullAvailPhys; public ulong ullTotalPageFile; public ulong ullAvailPageFile; public ulong ullTotalVirtual; public ulong ullAvailVirtual; public ulong ullAvailExtendedVirtual; }
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool GlobalMemoryStatusEx([In,Out] MEMORYSTATUSEX b);
  [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
  const int Block=16<<20, Page=4096;
  static readonly List<byte[]> blocks=new List<byte[]>();
  static readonly CultureInfo inv=CultureInfo.InvariantCulture;
  static string stopFile; static Process parent;
  static bool Stop(){ if(File.Exists(stopFile)) return true; try{ if(parent!=null && parent.HasExited) return true; }catch{ return true; } return false; }
  // Every page gets a number of its own (this process's id and a running count). Pages that are all alike are joined
  // by Windows when the engine asks it to join identical pages, which freed gigabytes of the bench's own filler.
  static readonly long pageBase=((long)Process.GetCurrentProcess().Id)<<32; static long pageCount=0;
  static void AddBlock(){ var b=new byte[Block]; for(int i=0;i<Block;i+=Page){ b[i]=1; long v=pageBase|(++pageCount); for(int k=0;k<8;k++) b[i+8+k]=(byte)(v>>(8*k)); } lock(blocks){ blocks.Add(b); } }
  static void Hold(int mb){ int n=(mb+15)/16; for(int i=0;i<n;i++) AddBlock(); }
  static long HeldMB(){ lock(blocks){ return (long)blocks.Count*16; } }
  static long TouchAll(){ byte[][] snap; lock(blocks){ snap=blocks.ToArray(); } long s=0; for(int k=0;k<snap.Length;k++){ var b=snap[k]; for(int i=0;i<Block;i+=Page){ b[i]++; s+=b[i]; } } return s; }
  static long ReadAll(){ byte[][] snap; lock(blocks){ snap=blocks.ToArray(); } long s=0; for(int k=0;k<snap.Length;k++){ var b=snap[k]; for(int i=0;i<Block;i+=Page){ s+=b[i]; } } return s; }
  static long AvailMB(){ var m=new MEMORYSTATUSEX(); GlobalMemoryStatusEx(m); return (long)(m.ullAvailPhys>>20); }
  static long CommitRoomMB(){ var m=new MEMORYSTATUSEX(); GlobalMemoryStatusEx(m); return (long)(m.ullAvailPageFile>>20); }
  static void Tail(string[] a,int at){ stopFile=a[at]; try{ parent=Process.GetProcessById(int.Parse(a[at+1])); }catch{ parent=null; } }
  static string Now(){ return DateTime.UtcNow.ToString("o",inv); }

  // game <MB> <seconds> <framesFile> <readyFile> <pagesTouchedPerFrame> <stopFile> <parentPid>
  static int Game(string[] a){
    int mb=int.Parse(a[1]); double secs=double.Parse(a[2],inv); string framesFile=a[3], ready=a[4]; int touches=int.Parse(a[5]); Tail(a,6);
    Hold(mb); timeBeginPeriod(1);
    int perBlock=Block/Page; long pages=(long)blocks.Count*perBlock; var rnd=new Random(12345);
    var at=new List<double>(60000); var len=new List<double>(60000);
    string startUtc=Now(); var sw=Stopwatch.StartNew(); File.WriteAllText(ready,startUtc);
    const double frameMs=1000.0/60.0; double next=frameMs,last=0; int n=0; long sink=0;
    while(sw.Elapsed.TotalSeconds<secs){
      for(int i=0;i<touches;i++){ long pg=(long)(rnd.NextDouble()*pages); if(pg>=pages) pg=pages-1; var b=blocks[(int)(pg/perBlock)]; int off=(int)(pg%perBlock)*Page; b[off]++; sink+=b[off]; }
      while(true){ double now=sw.Elapsed.TotalMilliseconds; if(now>=next) break; if(next-now>2.0) Thread.Sleep(1); else Thread.SpinWait(200); }
      double e=sw.Elapsed.TotalMilliseconds; at.Add(e); len.Add(e-last); last=e; next+=frameMs; if(next<e) next=e+frameMs;
      if((++n%30)==0 && Stop()) break;
    }
    var sb=new StringBuilder(); sb.Append("start\t").Append(startUtc).Append("\n");
    for(int i=0;i<at.Count;i++){ sb.Append(at[i].ToString("F1",inv)).Append("\t").Append(len[i].ToString("F3",inv)).Append("\n"); }
    File.WriteAllText(framesFile,sb.ToString()); GC.KeepAlive(sink); return 0;
  }
  // idle <MB> <readyFile> <wakeFile> <outFile> <stopFile> <parentPid>
  static int Idle(string[] a){
    int mb=int.Parse(a[1]); string ready=a[2], wake=a[3], outFile=a[4]; Tail(a,5);
    Hold(mb); File.WriteAllText(ready,Now()); bool woke=false; long sink=0;
    while(!Stop()){ Thread.Sleep(100); if(!woke && File.Exists(wake)){ var sw=Stopwatch.StartNew(); sink+=TouchAll(); File.WriteAllText(outFile,sw.Elapsed.TotalMilliseconds.ToString("F2",inv)); woke=true; } }
    GC.KeepAlive(sink); return 0;
  }
  // busy <MB> <periodMs> <readyFile> <outFile> <stopFile> <parentPid>
  static int Busy(string[] a){
    int mb=int.Parse(a[1]); int period=int.Parse(a[2]); string ready=a[3], outFile=a[4]; Tail(a,5);
    Hold(mb); string startUtc=Now(); var run=Stopwatch.StartNew(); File.WriteAllText(ready,startUtc);
    var sb=new StringBuilder(); sb.Append("start\t").Append(startUtc).Append("\n"); long sink=0;
    while(!Stop()){ double t=run.Elapsed.TotalMilliseconds; var sw=Stopwatch.StartNew(); sink+=TouchAll(); double ms=sw.Elapsed.TotalMilliseconds;
      sb.Append(t.ToString("F1",inv)).Append("\t").Append(ms.ToString("F3",inv)).Append("\n");
      int rest=period-(int)ms; int slept=0; while(slept<rest && !Stop()){ Thread.Sleep(100); slept+=100; } }
    File.WriteAllText(outFile,sb.ToString()); GC.KeepAlive(sink); return 0;
  }
  // press <availableTargetMB> <growMBPerSecond> <growSeconds> <keepBelowMB or 0> <mostExtraMB> <readyFile> <outFile> <stopFile> <parentPid>
  static int Press(string[] a){
    long target=long.Parse(a[1]); int growPerSec=int.Parse(a[2]); int growSecs=int.Parse(a[3]); long keepBelow=long.Parse(a[4]); long mostExtra=long.Parse(a[5]); string ready=a[6], outFile=a[7]; Tail(a,8);
    // Keeps what it holds in use, so Windows itself does not take it back under pressure.
    var user=new Thread(delegate(){ long s=0; while(true){ s+=ReadAll(); Thread.Sleep(200); } }); user.IsBackground=true; user.Start();
    bool commitShort=false;
    while(AvailMB()>target && !Stop()){ if(CommitRoomMB()<1536){ commitShort=true; break; } AddBlock(); }
    long heldAtReady=HeldMB(); long reached=AvailMB();
    File.WriteAllText(ready,"reached="+reached.ToString(inv)+" held="+heldAtReady.ToString(inv)+(commitShort?" commit-short":""));
    var run=Stopwatch.StartNew(); double grown=0; long extra=0;
    while(!Stop()){
      Thread.Sleep(250);
      double secs=run.Elapsed.TotalSeconds;
      if(growPerSec>0){ double due=Math.Min(secs,(double)growSecs)*growPerSec; while(due-grown>=16.0 && CommitRoomMB()>=1536){ AddBlock(); grown+=16.0; } }
      if(keepBelow>0){ while(AvailMB()>keepBelow && extra<mostExtra && CommitRoomMB()>=1536 && !Stop()){ AddBlock(); extra+=16; } }
    }
    File.WriteAllText(outFile,"heldAtReady="+heldAtReady.ToString(inv)+" grown="+((long)grown).ToString(inv)+" extra="+extra.ToString(inv)+" held="+HeldMB().ToString(inv));
    return 0;
  }
  static int Main(string[] a){
    try{
      if(a.Length==0) return 2;
      if(a[0]=="game") return Game(a);
      if(a[0]=="idle") return Idle(a);
      if(a[0]=="busy") return Busy(a);
      if(a[0]=="press") return Press(a);
      return 2;
    }catch(Exception e){ try{ Console.Error.WriteLine(e.ToString()); }catch{} return 1; }
  }
}
'@
$src=Join-Path $bin 'yumramprog.cs'
[IO.File]::WriteAllText($src,$programCs,(New-Object Text.UTF8Encoding $true))
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if(-not (Test-Path -LiteralPath $csc)){ throw 'The C# compiler that comes with Windows was not found.' }
$built=Join-Path $bin 'yumramprog.exe'
$said=& $csc /nologo /optimize+ /platform:x64 ("/out:{0}" -f $built) $src 2>&1
if($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $built)){ throw ('The test programs did not build: ' + ($said | Out-String)) }
$programNames='yumgame','yumidle','yumbusy','yumpress'
foreach($name in $programNames){ Copy-Item -LiteralPath $built -Destination (Join-Path $bin ($name+'.exe')) -Force }
if($BuildOnly){ 'Built the test programs in ' + $bin; return }

# ---------------------------------------------------------------- the runs
function Stop-Leftovers {
    # Only the bench's own programs, and only the copies in this run's bin folder.
    $n=0
    foreach($proc in @(Get-Process -Name $programNames -ErrorAction SilentlyContinue)){
        $path=''; try{ $path=[string]$proc.MainModule.FileName }catch{}
        if($path -and $path.StartsWith($bin,[StringComparison]::OrdinalIgnoreCase)){ try{ $proc.Kill(); $n++ }catch{} }
    }
    $n
}
$machine=[ordered]@{ TotalGB=$null; Logical=[Environment]::ProcessorCount; Windows=''; MemoryCompression=$null; PageCombining=$null; SysMain='' }
try{ $os=Get-CimInstance Win32_OperatingSystem; $machine.Windows=('{0} {1}' -f $os.Caption,$os.Version); $machine.TotalGB=[math]::Round([double]$os.TotalVisibleMemorySize/1MB,2) }catch{}
try{ $mm=Get-MMAgent; $machine.MemoryCompression=[bool]$mm.MemoryCompression; $machine.PageCombining=[bool]$mm.PageCombining }catch{}
try{ $machine.SysMain=[string](Get-Service SysMain -ErrorAction Stop).Status }catch{ $machine.SysMain='not found' }
$versions=@(
    [pscustomobject]@{ Key='Old'; Root=(Resolve-Path $OldRoot).Path }
    [pscustomobject]@{ Key='New'; Root=(Resolve-Path $NewRoot).Path })
$benchScript=Join-Path $PSScriptRoot 'Bench-Ram.ps1'
$runs=New-Object System.Collections.Generic.List[object]
for($pass=1;$pass -le $Passes;$pass++){
    $order=if($pass % 2 -eq 1){ @($versions[0],$versions[1]) }else{ @($versions[1],$versions[0]) }
    $treatOrder=if($pass % 2 -eq 1){ @($Treatments) }else{ $t=@($Treatments); [array]::Reverse($t); $t }
    foreach($scenario in $Scenarios){
        foreach($ver in $order){
            foreach($treatment in $treatOrder){
                $id=('p{0}-{1}-{2}-{3}' -f $pass,$scenario,$ver.Key,$treatment)
                $work=Join-Path $OutDir ('runs\' + $id); New-Item -ItemType Directory -Path $work -Force | Out-Null
                $outFile=Join-Path $work 'run.json'
                $psi=New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName=(Join-Path $PSHOME 'powershell.exe')
                $psi.Arguments=('-NoProfile -ExecutionPolicy Bypass -File "{0}" -CodeRoot "{1}" -BinDir "{2}" -WorkDir "{3}" -OutFile "{4}" -Scenario {5} -Treatment {6} -Seconds {7}{8}' -f $benchScript,$ver.Root,$bin,$work,$outFile,$scenario,$treatment,$Seconds,$(if($OnThisPc){' -OnThisPc'}else{''}))
                $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.CreateNoWindow=$true
                # Each run starts as a first start: its own settings folder, nothing learned from the run before.
                $appData=Join-Path $work 'appdata'; $localData=Join-Path $work 'localappdata'
                New-Item -ItemType Directory -Path $appData,$localData -Force | Out-Null
                $psi.EnvironmentVariables['APPDATA']=$appData; $psi.EnvironmentVariables['LOCALAPPDATA']=$localData
                $child=[Diagnostics.Process]::Start($psi)
                $stdout=$child.StandardOutput.ReadToEndAsync(); $stderr=$child.StandardError.ReadToEndAsync()
                $finished=$child.WaitForExit(($Seconds+900)*1000)
                if(-not $finished){ try{ $child.Kill() }catch{} }
                $said=''; try{ $said=[string](@(([string]$stdout.Result).Trim() -split "`r?`n") | Select-Object -Last 1) }catch{}; $errText=''; try{ $errText=([string]$stderr.Result).Trim() }catch{}
                $killed=Stop-Leftovers
                $run=$null
                if(Test-Path -LiteralPath $outFile){ try{ $run=[IO.File]::ReadAllText($outFile) | ConvertFrom-Json }catch{} }
                if($null -eq $run){ $run=[pscustomobject]@{ Version=''; Scenario=$scenario; Treatment=$treatment; Valid=$false; Notes=@(('No result. Finished in time: {0}. Exit code: {1}. {2}' -f $finished,$(if($finished){$child.ExitCode}else{'-'}),$errText.Substring(0,[math]::Min(600,$errText.Length)))) } }
                $run | Add-Member -NotePropertyName Pass -NotePropertyValue $pass -Force
                $run | Add-Member -NotePropertyName Which -NotePropertyValue $ver.Key -Force
                $run | Add-Member -NotePropertyName LeftoversStopped -NotePropertyValue $killed -Force
                $runs.Add($run)
                ('[{0}] {1}{2}' -f $id,$said,$(if(-not $run.Valid){'  NOT VALID: ' + (@($run.Notes) -join ' | ')}else{''}))
                # A run that is left out keeps its numbers here, so a disturbed run can be looked at.
                if(-not [bool]$run.Valid){ try{ ('    left out| test game pages {0}, hard-fault pages {1}, longest frame {2} ms, frames over 33 ms {3}, Available at the start/end {4}/{5} MB, smallest share at the start {6} %, trims seen idle/busy {7}/{8}' -f $run.Programs.Game.MeasureFaultPages,$run.Measure.HardFaultPages,$run.Game.Measure.LongestMs,$run.Game.Measure.FramesOver33Ms,$run.Measure.AvailableStartMB,$run.Measure.AvailableEndMB,$run.SmallestShareWhenMeasurementBeganPercent,$run.Programs.Idle.MeasureWorkingSetFalls,$run.Programs.Busy.MeasureWorkingSetFalls) }catch{} }
                # The version's own log for this run, into the job's output: which steps it took (the table only counts them).
                if($treatment -ne 'Nothing'){ $logFile=Join-Path $work 'engine.log'; if(Test-Path -LiteralPath $logFile){ $shown=0; foreach($logLine in [IO.File]::ReadAllLines($logFile)){ if($shown -ge 200){ '    log| (more lines left out)'; break }; '    log| ' + $logLine; $shown++ } } }
                Start-Sleep -Seconds 10
            }
        }
    }
}

# ---------------------------------------------------------------- the numbers
function Get-Median([double[]]$Values){ if($null -eq $Values -or $Values.Count -eq 0){ return $null }; $s=@($Values | Sort-Object); $n=$s.Count; if($n % 2 -eq 1){ return [double]$s[($n-1)/2] }; return ([double]$s[$n/2-1]+[double]$s[$n/2])/2.0 }
$metrics=@(
    @{ Name='Test programs the engine may clean';          Get={ param($r) $r.TestProgramsTheEngineMayClean } }
    @{ Name='Trims seen: idle programs';                   Get={ param($r) $r.Programs.Idle.MeasureWorkingSetFalls } }
    @{ Name='Trims seen: busy programs';                   Get={ param($r) $r.Programs.Busy.MeasureWorkingSetFalls } }
    @{ Name='Trims seen: test game';                       Get={ param($r) $r.Programs.Game.MeasureWorkingSetFalls } }
    @{ Name='Taken from idle programs (MB, all falls together)'; Get={ param($r) $r.Programs.Idle.MeasureWorkingSetFallMB } }
    @{ Name='Taken from busy programs (MB, all falls together)'; Get={ param($r) $r.Programs.Busy.MeasureWorkingSetFallMB } }
    @{ Name='Repeat trims seen: idle programs (a second fall or more of the same program)'; Get={ param($r) $r.Programs.Idle.MeasureRepeatFalls } }
    @{ Name='Idle programs: smallest working set (% of what they hold)'; Get={ param($r) $r.Programs.Idle.MeasureLowestWorkingSetPercent } }
    @{ Name='Busy programs: smallest working set (% of what they hold)'; Get={ param($r) $r.Programs.Busy.MeasureLowestWorkingSetPercent } }
    @{ Name='Pages idle programs had to get back, wake test';  Get={ param($r) $r.Programs.Idle.WakeFaultPages } }
    @{ Name='Pages busy programs had to get back';         Get={ param($r) $r.Programs.Busy.MeasureFaultPages } }
    @{ Name='Pages the pressure program touched (it grows on purpose when the goal is out of reach)'; Get={ param($r) $r.Programs.Press.MeasureFaultPages } }
    @{ Name='Pressure program: MB it added to stay under the bench''s ceiling for Available (whole run)'; Get={ param($r) if([double]$r.PressureKeepBelowMB -gt 0){ $r.PressureProgram.AddedToStayUnderCeilingMB } } }
    @{ Name='The bench''s ceiling for Available was reached (1 yes, 0 no)'; Get={ param($r) if([double]$r.PressureKeepBelowMB -gt 0 -and $null -ne $r.PressureProgram){ if([double]$r.PressureProgram.AddedToStayUnderCeilingMB -gt 0){ 1 }else{ 0 } } } }
    @{ Name='Pages the test game had to get back';         Get={ param($r) $r.Programs.Game.MeasureFaultPages } }
    @{ Name='Hard-fault pages, while measured';            Get={ param($r) $r.Measure.HardFaultPages } }
    @{ Name='Hard-fault pages, wake test';                 Get={ param($r) $r.Wake.HardFaultPages } }
    @{ Name='Pages taken back without disk, while measured'; Get={ param($r) $r.Measure.TransitionFaults } }
    @{ Name='Busy programs: slow uses of their memory';    Get={ param($r) $r.BusyTouch.MeasureSlow } }
    @{ Name='Busy programs: longest use (ms)';             Get={ param($r) $r.BusyTouch.MeasureLongestMs } }
    @{ Name='Test game: 99th-percentile frame (ms)';       Get={ param($r) $r.Game.Measure.P99Ms } }
    @{ Name='Test game: frames over twice the median';     Get={ param($r) $r.Game.Measure.FramesOverTwiceMedian } }
    @{ Name='Test game: longest frame (ms)';               Get={ param($r) $r.Game.Measure.LongestMs } }
    @{ Name='Test game: frames over 20 ms';                Get={ param($r) $r.Game.Measure.FramesOver20Ms } }
    @{ Name='Test game: frames over 33 ms';                Get={ param($r) $r.Game.Measure.FramesOver33Ms } }
    @{ Name='Before the run: Available (MB)';              Get={ param($r) $r.BeforeAvailableMB } }
    @{ Name='Before the run: committed (MB)';              Get={ param($r) $r.BeforeCommittedMB } }
    @{ Name='Available at the start (MB)';                 Get={ param($r) $r.Measure.AvailableStartMB } }
    @{ Name='Available, lowest (MB)';                      Get={ param($r) $r.AvailableLowestMB } }
    @{ Name='Available after 60 s (MB)';                   Get={ param($r) $r.AvailableAt60sMB } }
    @{ Name='Available at the end (MB)';                   Get={ param($r) $r.Measure.AvailableEndMB } }
    @{ Name='Commit peak (% of limit)';                    Get={ param($r) $r.CommitPeakPercent } }
    @{ Name='Committed at the start (MB)';                 Get={ param($r) $r.Measure.CommittedStartMB } }
    @{ Name='Committed at the end (MB)';                   Get={ param($r) $r.Measure.CommittedEndMB } }
    @{ Name='Idle programs: wake time, median (ms)';       Get={ param($r) $r.IdleWakeMedianMs } }
    @{ Name='Controller: time in its calls (ms)';          Get={ param($r) $r.EngineCallMsTotal } }
    @{ Name='Controller: longest call (ms)';               Get={ param($r) $r.EngineCallMsLongest } }
    @{ Name='Smallest share of its memory a test program held when the measurement began (%)'; Get={ param($r) $r.SmallestShareWhenMeasurementBeganPercent } }
    @{ Name='Controller: calls that ended in an error';     Get={ param($r) $r.EngineErrors } }
    @{ Name='Controller calls after which the engine no longer saw the test game'; Get={ param($r) $r.CallsAfterWhichTheEngineSawNoGame } }
    @{ Name='Bench process: processor seconds';            Get={ param($r) $r.BenchProcessCpuSeconds } }
    @{ Name='Bench process: memory in use (MB)';           Get={ param($r) $r.BenchProcessWorkingSetMB } }
    @{ Name='Bench process: memory reserved for it alone (MB)'; Get={ param($r) $r.BenchProcessPrivateMB } }
    @{ Name='Version''s own log: programs trimmed (information only)'; Get={ param($r) $r.VersionsOwnLog.ProgramsTrimmed } }
    @{ Name='Version''s own log: repeat trims, a program trimmed again in the same run (information only)'; Get={ param($r) $r.VersionsOwnLog.RepeatTrims } }
    @{ Name='Version''s own log: "Trimmed" lines (information only)'; Get={ param($r) $r.VersionsOwnLog.Trimmed } }
    @{ Name='Version''s own log: trims that emptied a program (information only)'; Get={ param($r) $r.VersionsOwnLog.EmptiedToZero } }
    @{ Name='Version''s own log: "Target not reachable" lines (information only)'; Get={ param($r) $r.VersionsOwnLog.NotReachable } }
    @{ Name='Version''s own log: "target reached" lines (information only)'; Get={ param($r) $r.VersionsOwnLog.Reached } }
    @{ Name='Version''s own log: "Automatic care is waiting" lines (information only)'; Get={ param($r) $r.VersionsOwnLog.CareWaiting } }
    @{ Name='Version''s own log: "Automatic clean did not run" lines, any reason (information only)'; Get={ param($r) $r.VersionsOwnLog.CleanNotRun } }
    @{ Name='Version''s own log: "did not run" lines for the CPU safety limit (information only)'; Get={ param($r) $r.VersionsOwnLog.CleanNotRunCpu } }
    @{ Name='Version''s own log: memory-area assist runs (information only)'; Get={ param($r) $r.VersionsOwnLog.AssistRuns } }
    @{ Name='Version''s own log: identical pages the assist joined (MB, information only)'; Get={ param($r) $r.VersionsOwnLog.AssistJoinedMB } }
    @{ Name='Version''s own log: Available the assist gave (MB, information only)'; Get={ param($r) $r.VersionsOwnLog.AssistGainMB } }
)
function Get-Value($Run,[scriptblock]$Getter){ if($null -eq $Run -or -not [bool]$Run.Valid){ return $null }; $v=$null; try{ $v=& $Getter $Run }catch{}; if($null -eq $v){ return $null }; [double]$v }
function Format-Number($Value){ if($null -eq $Value){ return '-' }; $d=[double]$Value; if([math]::Abs($d) -ge 100 -or $d -eq [math]::Floor($d)){ return $d.ToString('N0',[Globalization.CultureInfo]::InvariantCulture) }; $d.ToString('N2',[Globalization.CultureInfo]::InvariantCulture) }
function Format-Range($Values){ $v=@($Values.ToArray()); if($v.Count -eq 0){ return '-' }; $m=$v | Measure-Object -Minimum -Maximum; if($m.Minimum -eq $m.Maximum){ return (Format-Number $m.Minimum) }; (Format-Number $m.Minimum) + ' to ' + (Format-Number $m.Maximum) }
$all=@($runs.ToArray())
$oldVersion=[string](@($all | Where-Object { $_.Which -eq 'Old' -and $_.Version } | Select-Object -First 1).Version)
$newVersion=[string](@($all | Where-Object { $_.Which -eq 'New' -and $_.Version } | Select-Object -First 1).Version)
$md=New-Object System.Collections.Generic.List[string]
if($OldLabel){ $oldVersion=('{0} ({1})' -f $oldVersion,$OldLabel) }; if($NewLabel){ $newVersion=('{0} ({1})' -f $newVersion,$NewLabel) }
$md.Add('# Memory bench: old = ' + $oldVersion + ', new = ' + $newVersion); $md.Add('')
$md.Add(('Machine: {0}, {1} GB, {2} logical processors. Memory compression: {3}. SysMain: {4}.' -f $machine.Windows,$machine.TotalGB,$machine.Logical,$machine.MemoryCompression,$machine.SysMain))
$md.Add(('{0} passes, {1} s measured per treatment. Pass 1 is warm-up and is left out of the middle values below.' -f $Passes,$Seconds))
$notValid=@($all | Where-Object { -not [bool]$_.Valid })
$md.Add(('Runs: {0}. Not valid: {1}.' -f $all.Count,$notValid.Count))
$seenAs=(@($all | Where-Object { $_.TestProgramsSeenAs } | ForEach-Object { [string]$_.TestProgramsSeenAs } | Sort-Object -Unique) -join '; ')
$md.Add(('The idle and busy test programs are filed by hand as background programs. The engine then sees them as: {0}.' -f $(if($seenAs){ $seenAs }else{ '-' })))
$md.Add(''); $md.Add('Numbers only. What counts as a pass or a fail is QA''s gate. "Trims seen" is the bench''s own count: a test program''s working set was at least 32 MB smaller than one second before. A busy program takes its memory straight back, so for those "pages they had to get back" says more. Windows trims on its own under pressure too: compare with the "Nothing" arm. The test programs are filed by hand as ordinary programs (as a person can in the app); without that the engine leaves an unsigned program alone.'); $md.Add('')
$summary=New-Object System.Collections.Generic.List[object]
foreach($scenario in $Scenarios){
    foreach($treatment in $Treatments){
        $md.Add("## $scenario, $treatment"); $md.Add('')
        # Per side: runs made and runs left out, with the reason. If one side loses clearly more runs, QA treats the
        # comparison as void.
        foreach($side in 'Old','New'){
            $mine=@($all | Where-Object { $_.Scenario -eq $scenario -and $_.Treatment -eq $treatment -and $_.Which -eq $side }); $leftOut=@($mine | Where-Object { -not [bool]$_.Valid })
            $why=@($leftOut | ForEach-Object { $noteText=(@($_.Notes) -join ' '); if($noteText -match 'Windows itself had trimmed'){ 'trimmed by Windows before the engine was called' }elseif($noteText -match 'may clean only'){ 'the engine could not pick every test program' }else{ 'another reason, see the list at the end' } } | Group-Object | ForEach-Object { '{0} x {1}' -f $_.Count,$_.Name })
            $md.Add(('{0} side: {1} runs made (warm-up pass included), {2} left out{3}.' -f $side,$mine.Count,$leftOut.Count,$(if($why.Count -gt 0){ ': ' + ($why -join '; ') }else{ '' })))
        }
        $md.Add('')
        $md.Add('| Measure | Old, middle | Old, lowest to highest | New, middle | New, lowest to highest | New minus old, middle of the per-pass differences | Differences, lowest to highest | Warm-up pass: old / new |'); $md.Add('|---|---|---|---|---|---|---|---|')
        foreach($metric in $metrics){
            $oldVals=New-Object System.Collections.Generic.List[double]; $newVals=New-Object System.Collections.Generic.List[double]; $diffs=New-Object System.Collections.Generic.List[double]; $warm=@('-','-')
            for($pass=1;$pass -le $Passes;$pass++){
                $o=Get-Value (@($all | Where-Object { $_.Pass -eq $pass -and $_.Scenario -eq $scenario -and $_.Treatment -eq $treatment -and $_.Which -eq 'Old' }) | Select-Object -First 1) $metric.Get
                $w=Get-Value (@($all | Where-Object { $_.Pass -eq $pass -and $_.Scenario -eq $scenario -and $_.Treatment -eq $treatment -and $_.Which -eq 'New' }) | Select-Object -First 1) $metric.Get
                if($pass -eq 1 -and $Passes -gt 1){ $warm=@((Format-Number $o),(Format-Number $w)); continue }
                if($null -ne $o){ $oldVals.Add($o) }; if($null -ne $w){ $newVals.Add($w) }; if($null -ne $o -and $null -ne $w){ $diffs.Add($w-$o) }
            }
            if($oldVals.Count -eq 0 -and $newVals.Count -eq 0){ continue }
            $mo=Get-Median ([double[]]$oldVals.ToArray()); $mn=Get-Median ([double[]]$newVals.ToArray()); $mdiff=Get-Median ([double[]]$diffs.ToArray())
            $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} / {8} |' -f $metric.Name,(Format-Number $mo),(Format-Range $oldVals),(Format-Number $mn),(Format-Range $newVals),(Format-Number $mdiff),(Format-Range $diffs),$warm[0],$warm[1]))
            $summary.Add([pscustomobject]@{ Scenario=$scenario; Treatment=$treatment; Measure=$metric.Name; Old=@($oldVals.ToArray()); New=@($newVals.ToArray()); OldMiddle=$mo; NewMiddle=$mn; DifferenceMiddle=$mdiff })
        }
        $md.Add('')
    }
}
if($notValid.Count -gt 0){ $md.Add('## Runs that are not valid'); $md.Add(''); foreach($bad in $notValid){ $md.Add(('- Pass {0}, {1}, {2}, {3}: {4}' -f $bad.Pass,$bad.Scenario,$bad.Which,$bad.Treatment,(@($bad.Notes) -join ' | '))) }; $md.Add('') }
$md.Add('## Limits'); $md.Add('')
$md.Add('- The test game is not a real game engine: no graphics card, no video memory, no driver.')
$md.Add('- The engine does not know the test programs, so the bench files them by hand as background programs. The engine then picks them a little more readily than real programs: the trim counts here are an upper bound. How often real programs are trimmed needs a real log.')
$md.Add('- The test game is filed by hand like the other test programs. So, as with a signed game the engine knows, only the engine''s own "this is the game" rule keeps it out of trimming.')
$md.Add('- "AutomaticNothingFiled" is automatic care with no test program filed: the engine cannot trim them, so it shows what its other steps do and cost.')
$md.Add('- The runner is an administrator, as YUMRAM is when Windows'' question at the start is answered with Yes or it starts through its own task. Started without administrator rights, the engine''s system-wide steps do not run.')
$md.Add('- The memory the test programs hold differs on every page and stays different while they run, so the engine''s joining of identical pages finds nothing to join in it. The bench therefore shows nothing about what joining identical pages gives or costs on a real PC, in either direction. The "assist" rows only show what it did here.')
$md.Add('- With the goal out of reach the pressure program adds memory to hold Available under a ceiling (the goal minus 300 MB). Once that ceiling is reached, Available is set by the bench, not by the version: read "MB it added" instead. The other situations have no ceiling.')
$md.Add('- "Target reached" is not written to the log by the engine itself (the app''s window writes it), so that row says nothing here.')
$md.Add('- The engine runs inside the bench''s own process: no window, no worker. "Bench process" figures are that process, not the whole app.')
$md.Add('- A runner on Windows Server manages memory a little differently from Windows 11 (see the machine line above).')
$md.Add('- Free RAM, Deep clean and the file-cache part of the design are not in this first piece.')
$doc=[pscustomobject]@{ Bench=1; Created=[datetime]::UtcNow.ToString('o'); Machine=[pscustomobject]$machine; OldVersion=$oldVersion; NewVersion=$newVersion; Passes=$Passes; Seconds=$Seconds; Scenarios=$Scenarios; Treatments=$Treatments; Summary=@($summary.ToArray()); Runs=$all }
[IO.File]::WriteAllText((Join-Path $OutDir 'ram-bench.json'),(ConvertTo-Json -InputObject $doc -Depth 8 -Compress),(New-Object Text.UTF8Encoding $false))
[IO.File]::WriteAllText((Join-Path $OutDir 'ram-bench.md'),(($md.ToArray()) -join "`r`n")+"`r`n",(New-Object Text.UTF8Encoding $false))
('Wrote ' + (Join-Path $OutDir 'ram-bench.md'))
