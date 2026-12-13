#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.28.9 (GitHub #59): proves that a faster scan engine finds EXACTLY what the old one finds. Read only - it scans, it
  never moves anything.
  Two engines are built side by side in this one process: the OLD one from a git commit (default 33c598a, the engine
  before the #59 speed work) and the NEW one from Core\ScanEngine.cs in this folder. Both load the same threat database
  (Core\Rules plus the installed threat-db folder) and check every file in the chosen folders, one after the other,
  on several worker threads. For each file they must agree on:
    - every find: layer (hash, rule, heuristic), threat name, path (archive entries and hidden streams included),
      detail, rule file and the SHA-256 of the bytes checked,
    - whether the file was "partly checked" (an archive limit, a damaged part, a time limit),
    - whether the file could not be read at all.
  A file whose size or write time moved while it was compared (a log being written) is compared once more; if it keeps
  changing it is listed as "changed while compared", not as a difference. A file where one engine disagrees with itself
  on two runs of an unchanged file is listed too (counted as a difference when it is the new engine).
  Time limits: by default the per-file budget for regexes without a literal piece is turned off and every regex gets
  -RegexTimeoutSeconds (30 s), on both engines - so the comparison tests what the engines match, not how busy the PC
  was. -ProductionLimits keeps YUMRAM's own limits (then "partly checked" can differ by timing alone).
  -AllRules also switches on the rules YUMRAM keeps off for false alarms: they fire on ordinary files, so the
  comparison sees many more finds (every one must still be the same).
  Resumable: progress goes to -State (default: a folder in C:\YUMRAM-testdata named after the folders, the sample size
  and the two engine sources - a changed engine starts its own; outside a Full scan's folders, as its file lists name
  rule files and a rule matches them). Run the same command again to continue where it stopped (Ctrl+C
  is safe); -Restart starts over. A summary (summary.md in the state folder, also printed) comes at the end.
  Exit code: 0 = every file compared and identical; 1 = at least one difference; 2 = stopped before the end. 3 = no threat-database rule files found (nothing real to compare).
  Usage (folders as a list, or as one text with ";" between them):
    Tools\Compare-ScanEngines.ps1 -Folder 'C:\Program Files','C:\ProgramData',$env:USERPROFILE
    powershell -NoProfile -ExecutionPolicy Bypass -File Tools\Compare-ScanEngines.ps1 -Folder "C:\Program Files;C:\ProgramData;%USERPROFILE%"
    Tools\Compare-ScanEngines.ps1 -MaxFiles 4000      (evenly spread sample of System32 and Program Files)
#>
param(
    [string[]]$Folder=@((Join-Path $env:windir 'System32'),$env:ProgramFiles),
    [int]$MaxFiles=0,
    [string]$BaseCommit='33c598a',
    [string]$BaseSource='',
    [string]$NewSource='',
    [string]$ThreatDb='',
    [string]$State='',
    [int]$Threads=0,
    [int]$RegexTimeoutSeconds=30,
    [switch]$ProductionLimits,
    [switch]$AllRules,
    [switch]$Restart,
    [int]$ProgressSeconds=60
)
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
# Folders may also be given as one text with ";" between them (handy from cmd.exe or powershell -File).
$Folder=@($Folder | ForEach-Object { [string]$_ -split ';' } | Where-Object { $_ -and [IO.Directory]::Exists($_) } | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') })
if(-not $Folder.Count){ throw 'None of the folders exist.' }
if($Threads -le 0){ $Threads=[Math]::Max(1,[Math]::Min([Environment]::ProcessorCount-1,8)) }
$utf8=New-Object Text.UTF8Encoding $false

# ---------------------------------------------------------------- the two engines
function Get-CompareGitBlob([string]$Commit,[string]$Path){
    # Raw bytes from git (PowerShell's own pipe would re-encode the text).
    $psi=New-Object Diagnostics.ProcessStartInfo 'git',('-C "{0}" show {1}:{2}' -f $repoRoot,$Commit,$Path)
    $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.CreateNoWindow=$true
    $p=[Diagnostics.Process]::Start($psi)
    $ms=New-Object IO.MemoryStream; $p.StandardOutput.BaseStream.CopyTo($ms); $err=$p.StandardError.ReadToEnd(); $p.WaitForExit()
    if($p.ExitCode -ne 0){ throw ('git show {0}:{1} failed: {2} (a checkout with only the latest commit lacks it: run git fetch --unshallow, or pass -BaseSource)' -f $Commit,$Path,$err.Trim()) }
    $b=$ms.ToArray(); $off=0; if($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF){ $off=3 }
    return [Text.Encoding]::UTF8.GetString($b,$off,$b.Length-$off)
}
$hook=@'

namespace __NS__
{
    // Added by Tools\Compare-ScanEngines.ps1 only (never part of YUMRAM): one file's result as plain text lines.
    public static class CompareHook
    {
        public static System.Func<string, string[]> Make(Engine e) { return delegate (string p) { return Scan(e, p); }; }
        public static string[] Scan(Engine e, string path)
        {
            var r = new System.Collections.Generic.List<string>(); string head;
            try
            {
                Engine.tCut = false;
                var hits = e.ScanFile(path);
                head = Engine.tCut ? "cut" : "full";
                foreach (ScanHit h in hits) r.Add(h.Layer + "|" + h.Threat + "|" + h.Path + "|" + h.Detail + "|" + h.RuleFile + "|" + h.Sha256);
            }
            catch (System.Exception ex) { r.Clear(); head = "error " + ex.GetType().Name; }
            r.Sort(System.StringComparer.Ordinal); r.Insert(0, head); return r.ToArray();
        }
        // Every regex string gets the same, generous time limit (the comparison is about what is matched).
        public static int SetRegexTimeout(Engine e, int ms)
        {
            var f = typeof(Engine).GetField("rules", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
            var rules = (System.Collections.Generic.List<Rule>)f.GetValue(e); int n = 0; var t = System.TimeSpan.FromMilliseconds(ms);
            foreach (Rule r in rules)
                foreach (StrDef s in r.Strings)
                {
                    if (s.Rx == null) continue;
                    s.Rx = new System.Text.RegularExpressions.Regex(s.Rx.ToString(), s.Rx.Options, t);
                    if (s.RxBig != null) s.RxBig = new System.Text.RegularExpressions.Regex(s.RxBig.ToString(), s.RxBig.Options, t);
                    n++;
                }
            return n;
        }
    }
}
'@
function Add-CompareEngine([string]$Source,[string]$Ns){
    if(($Ns+'.Engine') -as [type]){ return }
    $n=[regex]::Matches($Source,'(?m)^namespace YumScan\s*$').Count
    if($n -ne 1){ throw "The engine source must have exactly one 'namespace YumScan' line (found $n)." }
    $src=([regex]::Replace($Source,'(?m)^namespace YumScan(\s*)$',('namespace '+$Ns+'$1')))+$hook.Replace('__NS__',$Ns)
    Add-Type -TypeDefinition $src -ReferencedAssemblies @('System.IO.Compression')
}
function Get-CompareRuleFiles {
    $files=@()
    $own=Join-Path $repoRoot 'Core\Rules'
    if([IO.Directory]::Exists($own)){ $files+=@(Get-ChildItem -LiteralPath $own -File -Include *.yar,*.yara,*.hsb,*.hdb,yumram-false-alarms.txt -Recurse) }
    $db=$ThreatDb; if(-not $db){ try{ $db=Get-YumThreatDbFolder }catch{} }
    if($db -and [IO.Directory]::Exists($db)){ $files+=@(Get-ChildItem -LiteralPath $db -File | Where-Object { ($_.Name -match '^yumram_.+\.(yar|yara|hsb|hdb)$' -and $_.Name -ne 'yumram_own.yar') -or $_.Name -eq 'yumram_disabled.txt' }) }
    return @($files)
}
$ruleFiles=Get-CompareRuleFiles
# 5.28.9 (QA, 2026-12-13): a worktree's threat-db folder is not in git, so it can be empty - then only Core\Rules would be
# compared and "identical" would say little. Stop instead, and say which folder was read.
if(-not @($ruleFiles | Where-Object { $_.Name -match '^yumram_.+\.(yar|yara)$' }).Count){ [Console]::Out.WriteLine('No threat-database rule files in {0}. Pass -ThreatDb with the folder of the database to compare (for example a copy of the installed one).' -f $(if($ThreatDb){$ThreatDb}else{'the threat-db folder YUMRAM uses'})); exit 3 }

if($BaseSource){ $oldText=[IO.File]::ReadAllText($BaseSource) } else { $oldText=Get-CompareGitBlob $BaseCommit 'Core/ScanEngine.cs' }
if(-not $NewSource){ $NewSource=Join-Path $repoRoot 'Core\ScanEngine.cs' }
$newText=[IO.File]::ReadAllText($NewSource)
# The progress folder belongs to these folders, this sample size and these two exact engine sources: another engine
# (a later change) gets its own folder, so its results never mix with an earlier run's.
function Get-CompareKey([string]$Text){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{ return (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) | Select-Object -First 6 | ForEach-Object { $_.ToString('x2') }) -join '') }finally{ $sha.Dispose() }
}
$engineKey=Get-CompareKey ($oldText+'|'+$newText+'|'+$ProductionLimits+'|'+$RegexTimeoutSeconds+'|'+$AllRules)
if(-not $State){ $State=Join-Path 'C:\YUMRAM-testdata' ('yum-compare-'+(Get-CompareKey ((($Folder | ForEach-Object { $_.ToLowerInvariant() }) -join '|')+'|'+$MaxFiles+'|'+$engineKey))) }
$State=[IO.Path]::GetFullPath($State)
if($Restart -and [IO.Directory]::Exists($State)){ [IO.Directory]::Delete($State,$true) }
if(-not [IO.Directory]::Exists($State)){ [void][IO.Directory]::CreateDirectory($State) }
[Console]::Out.WriteLine(('Building the old engine ({0}) and the new engine ({1}) ...' -f $(if($BaseSource){$BaseSource}else{'commit '+$BaseCommit}),$NewSource))
Add-CompareEngine $oldText 'YumScanBase'
Add-CompareEngine $newText 'YumScanNew'

function New-CompareEngine([string]$Ns){
    $e=New-Object ($Ns+'.Engine')
    foreach($f in $ruleFiles){
        try{ if($f.Name -in 'yumram_disabled.txt','yumram-false-alarms.txt'){ if(-not $AllRules){ $e.LoadDisabledFile($f.FullName) } } elseif($f.Extension -in '.hsb','.hdb'){ $e.LoadHashFile($f.FullName) } else { $e.LoadRulesFile($f.FullName) } }
        catch{ [void]$e.Report.Problems.Add(('{0}: {1}' -f $f.Name,$_.Exception.Message)) }
    }
    if(-not $ProductionLimits){
        $e.RegexBudgetMs=[int]::MaxValue/16
        $hookType=[type]($Ns+'.CompareHook'); [void]$hookType::SetRegexTimeout($e,[int]($RegexTimeoutSeconds*1000))
    }
    return $e
}
$eOld=New-CompareEngine 'YumScanBase'
$eNew=New-CompareEngine 'YumScanNew'
if($eOld.RuleCount -ne $eNew.RuleCount -or $eOld.HashCount -ne $eNew.HashCount){
    [Console]::Out.WriteLine(('The engines loaded different databases: old {0} rules / {1} fingerprints, new {2} / {3}.' -f $eOld.RuleCount,$eOld.HashCount,$eNew.RuleCount,$eNew.HashCount)); exit 1
}

# ---------------------------------------------------------------- the worker threads (C#)
if(-not ('YumCompare.Runner' -as [type])){
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
namespace YumCompare
{
    public sealed class Runner
    {
        public Func<string, string[]> A, B;
        public string[] Files; public bool[] Done; public int Threads = 8;
        public long MaxFileBytes = 200L * 1024 * 1024, BigBytes = 16L * 1024 * 1024;
        public System.Collections.Concurrent.ConcurrentQueue<string> Lines = new System.Collections.Concurrent.ConcurrentQueue<string>();
        public volatile bool Stop; public int Finished;
        int next = -1; long sinceGc; readonly object bigLock = new object(); readonly List<Thread> threads = new List<Thread>();
        public void Start()
        {
            for (int i = 0; i < Threads; i++)
            {
                var t = new Thread(Work, 16 * 1024 * 1024); t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start(); threads.Add(t);
            }
        }
        public bool Alive { get { foreach (var t in threads) if (t.IsAlive) return true; return false; } }
        void Work()
        {
            while (!Stop)
            {
                int i = Interlocked.Increment(ref next); if (i >= Files.Length) break; if (Done[i]) continue;
                string line;
                try { line = One(i, Files[i]); } catch (Exception ex) { line = i + "\tE\t" + Clean(ex.GetType().Name + ": " + ex.Message); }
                Lines.Enqueue(line); Interlocked.Increment(ref Finished);
            }
        }
        static string Clean(string s) { return (s ?? "").Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' '); }
        static string Join(string[] r) { var l = new List<string>(); foreach (string s in r) l.Add(Clean(s)); return string.Join(" ;; ", l.ToArray()); }
        static bool Same(string[] a, string[] b)
        {
            if (a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++) if (!string.Equals(a[i], b[i], StringComparison.Ordinal)) return false;
            return true;
        }
        static string Stamp(string p) { try { var f = new FileInfo(p); return f.Exists ? f.Length + ":" + f.LastWriteTimeUtc.Ticks : "gone"; } catch (Exception) { return "?"; } }
        static long Ms(long ticks) { return ticks * 1000 / System.Diagnostics.Stopwatch.Frequency; }
        string One(int i, string p)
        {
            FileInfo fi; FileAttributes at; long len;
            try { fi = new FileInfo(p); if (!fi.Exists) return i + "\tX\tgone"; at = fi.Attributes; len = fi.Length; }
            catch (Exception ex) { return i + "\tX\tinfo " + ex.GetType().Name; }
            // The same files YUMRAM's folder scan skips: links, online-only cloud files, empty and too-big files.
            if ((at & FileAttributes.ReparsePoint) != 0) return i + "\tX\tlink";
            if ((at & FileAttributes.Offline) != 0 || ((int)at & 0x400000) != 0 || ((int)at & 0x40000) != 0) return i + "\tX\tonline-only";
            if (len == 0 || len > MaxFileBytes) return i + "\tX\tsize";
            bool big = len >= BigBytes;
            if (big) Monitor.Enter(bigLock);   // big files one at a time (memory)
            try
            {
                for (int attempt = 0; ; attempt++)
                {
                    string s0 = Stamp(p);
                    long t0 = System.Diagnostics.Stopwatch.GetTimestamp(); string[] a = A(p);
                    long t1 = System.Diagnostics.Stopwatch.GetTimestamp(); string[] b = B(p);
                    long t2 = System.Diagnostics.Stopwatch.GetTimestamp();
                    string s1 = Stamp(p);
                    string ms = Ms(t1 - t0) + "\t" + Ms(t2 - t1);
                    if (Same(a, b)) return i + "\tS\t" + ms + "\t" + (a[0] == "full" ? "0" : a[0] == "cut" ? "1" : "2") + "\t" + (a.Length - 1);
                    if (s0 != s1) { if (attempt < 2) continue; return i + "\tC\t" + ms + "\t" + Join(a) + "\t" + Join(b); }
                    // A difference on an unchanged file: both engines run again, to tell a real difference from an
                    // engine that does not give the same answer twice.
                    string[] a2 = A(p), b2 = B(p); string s2 = Stamp(p);
                    if (s2 != s0) { if (attempt < 2) continue; return i + "\tC\t" + ms + "\t" + Join(a) + "\t" + Join(b); }
                    bool aOk = Same(a, a2), bOk = Same(b, b2);
                    if (aOk && bOk) return i + "\tD\t" + ms + "\t" + Join(a) + "\t" + Join(b);
                    return i + "\tU" + (bOk ? "o" : "n") + "\t" + ms + "\t" + Join(a) + " || " + Join(a2) + "\t" + Join(b) + " || " + Join(b2);
                }
            }
            finally
            {
                if (big) Monitor.Exit(bigLock);
                if (Interlocked.Add(ref sinceGc, Math.Min(len, 64L * 1024 * 1024) * 10) > 3L * 1024 * 1024 * 1024)
                {
                    Interlocked.Exchange(ref sinceGc, 0);
                    System.Runtime.GCSettings.LargeObjectHeapCompactionMode = System.Runtime.GCLargeObjectHeapCompactionMode.CompactOnce; GC.Collect();
                }
            }
        }
        // Every file under the folders, sorted; folder links are not followed (as in YUMRAM's folder scan).
        public static List<string> List(string[] roots, string[] skip)
        {
            var all = new List<string>(); var stack = new Stack<string>();
            foreach (string r in roots) stack.Push(r);
            while (stack.Count > 0)
            {
                string d = stack.Pop(); bool skipped = false;
                foreach (string s in skip) if (string.Equals(d.TrimEnd('\\'), s.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) { skipped = true; break; }
                if (skipped) continue;
                try { foreach (string f in Directory.EnumerateFiles(d)) all.Add(f); } catch (Exception) { }
                try
                {
                    foreach (string s in Directory.EnumerateDirectories(d))
                    {
                        try { if ((File.GetAttributes(s) & FileAttributes.ReparsePoint) != 0) continue; } catch (Exception) { continue; }
                        stack.Push(s);
                    }
                }
                catch (Exception) { }
            }
            all.Sort(StringComparer.OrdinalIgnoreCase);
            return all;
        }
    }
}
'@
}

# ---------------------------------------------------------------- the file list (made once, kept for resuming)
$listFile=Join-Path $State 'files.txt'; $infoFile=Join-Path $State 'info.txt'; $resFile=Join-Path $State 'results.tsv'; $sumFile=Join-Path $State 'summary.md'
$info=('Folders: {0}; sample: {1}; engines {2}' -f ($Folder -join '; '),$(if($MaxFiles -gt 0){$MaxFiles}else{'all files'}),$engineKey)
if([IO.File]::Exists($listFile) -and [IO.File]::Exists($infoFile) -and ([IO.File]::ReadAllText($infoFile)).Trim() -eq $info){
    $files=[IO.File]::ReadAllLines($listFile)
    [Console]::Out.WriteLine(('Resuming: {0:N0} files listed in {1}' -f $files.Count,$State))
} else {
    if([IO.File]::Exists($resFile)){ [IO.File]::Delete($resFile) }
    [Console]::Out.WriteLine('Listing files ...')
    $all=[YumCompare.Runner]::List([string[]]$Folder,[string[]]@($State))
    if($MaxFiles -gt 0 -and $all.Count -gt $MaxFiles){ $step=$all.Count/$MaxFiles; $files=[string[]]@(for($i=0;$i -lt $MaxFiles;$i++){ $all[[int][Math]::Floor($i*$step)] }) } else { $files=$all.ToArray() }
    [IO.File]::WriteAllLines($listFile,$files,$utf8); [IO.File]::WriteAllText($infoFile,$info,$utf8)
}
$done=New-Object bool[] $files.Count; $already=0
if([IO.File]::Exists($resFile)){
    foreach($l in [IO.File]::ReadLines($resFile)){ $t=$l.IndexOf("`t"); if($t -gt 0){ $ix=0; if([int]::TryParse($l.Substring(0,$t),[ref]$ix) -and $ix -lt $done.Length -and -not $done[$ix]){ $done[$ix]=$true; $already++ } } }
}

# ---------------------------------------------------------------- run
$r=New-Object YumCompare.Runner
$r.A=[YumScanBase.CompareHook]::Make($eOld); $r.B=[YumScanNew.CompareHook]::Make($eNew)
$r.Files=$files; $r.Done=$done; $r.Threads=$Threads
[Console]::Out.WriteLine(('{0:N0} files, {1:N0} already compared, {2} worker(s). Database: {3:N0} rules, {4:N0} fingerprints. Limits: {5}. Progress: {6}' -f $files.Count,$already,$Threads,$eNew.RuleCount,$eNew.HashCount,$(if($ProductionLimits){"YUMRAM's own"}else{"regex time limit $RegexTimeoutSeconds s, no per-file budget"}),$resFile))
$w=New-Object IO.StreamWriter($resFile,$true,$utf8)
$sw=[Diagnostics.Stopwatch]::StartNew(); $nextShow=$ProgressSeconds; $diffSoFar=0; $complete=$false
try{
    $r.Start()
    while($true){
        $alive=$r.Alive
        $line=$null; $n=0
        while($r.Lines.TryDequeue([ref]$line)){ $w.WriteLine($line); $n++; if($line -match "^\d+`t(D|Un)`t"){ $diffSoFar++; [Console]::Out.WriteLine('  DIFFERENCE: '+$files[[int]($line.Substring(0,$line.IndexOf("`t")))]) } }
        if($n){ $w.Flush() }
        if(-not $alive){ break }
        if($sw.Elapsed.TotalSeconds -ge $nextShow){
            $nextShow+=$ProgressSeconds; $f=[int]$r.Finished; $left=$files.Count-$already-$f; $rate=$f/[Math]::Max(1,$sw.Elapsed.TotalSeconds)
            [Console]::Out.WriteLine(('  {0:yyyy-MM-dd HH:mm} {1:N0} of {2:N0} files ({3:N1}/s), {4} difference(s), about {5:N1} h left' -f (Get-Date),($already+$f),$files.Count,$rate,$diffSoFar,($left/[Math]::Max(0.01,$rate)/3600)))
        }
        Start-Sleep -Milliseconds 500
    }
    $complete=$true
} finally {
    $r.Stop=$true
    $line=$null; while($r.Lines.TryDequeue([ref]$line)){ $w.WriteLine($line) }
    $w.Flush(); $w.Dispose()
}

# ---------------------------------------------------------------- summary (over every run of this comparison)
$seen=New-Object bool[] $files.Count
$c=@{S=0;D=0;Uo=0;Un=0;C=0;X=0;E=0}; $skip=@{}; $msOld=[long]0; $msNew=[long]0; $partly=0; $unread=0; $withFinds=0
$diffs=New-Object Collections.Generic.List[string]; $other=New-Object Collections.Generic.List[string]
foreach($l in [IO.File]::ReadLines($resFile)){
    $p=$l.Split("`t"); $ix=0; if($p.Count -lt 2 -or -not [int]::TryParse($p[0],[ref]$ix) -or $ix -ge $files.Count -or $seen[$ix]){ continue }
    $seen[$ix]=$true; $k=$p[1]; if(-not $c.ContainsKey($k)){ $k='E' }; $c[$k]++
    switch($k){
        'S' { $msOld+=[long]$p[2]; $msNew+=[long]$p[3]; if($p[4] -eq '1'){ $partly++ } elseif($p[4] -eq '2'){ $unread++ }; if([int]$p[5] -gt 0){ $withFinds++ } }
        'X' { $why=($p[2] -split ' ')[0]; $skip[$why]=1+[int]$skip[$why] }
        'D' { $diffs.Add(("- {0}`n  - old: {1}`n  - new: {2}" -f $files[$ix],$p[4],$p[5])) }
        'Un' { $diffs.Add(("- {0} (the new engine gave two different answers)`n  - old: {1}`n  - new: {2}" -f $files[$ix],$p[4],$p[5])) }
        'Uo' { $other.Add(("- {0} (the OLD engine gave two different answers; the new one was steady)`n  - old: {1}`n  - new: {2}" -f $files[$ix],$p[4],$p[5])) }
        'C' { $other.Add(("- {0} (changed while compared)" -f $files[$ix])) }
        'E' { $other.Add(("- {0} (not compared: {1})" -f $files[$ix],($p[2..($p.Count-1)] -join ' '))) }
    }
}
$compared=$c.S+$c.D+$c.Un+$c.Uo+$c.C
$missing=0; foreach($b in $seen){ if(-not $b){ $missing++ } }
$sb=New-Object Text.StringBuilder
[void]$sb.AppendLine(('## Scan engine comparison {0:yyyy-MM-dd HH:mm}' -f (Get-Date)))
[void]$sb.AppendLine('')
[void]$sb.AppendLine(('Old engine: {0}. New engine: {1}. Database: {2:N0} rules, {3:N0} fingerprints. Limits: {4}.{5}' -f $(if($BaseSource){$BaseSource}else{'commit '+$BaseCommit}),$NewSource,$eNew.RuleCount,$eNew.HashCount,$(if($ProductionLimits){"YUMRAM's own"}else{"regex time limit $RegexTimeoutSeconds s, no per-file budget"}),$(if($AllRules){' Rules switched off for false alarms: on.'}else{''})))
[void]$sb.AppendLine(('{0}: {1:N0} files listed.' -f $info,$files.Count))
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| | Files |'); [void]$sb.AppendLine('|---|---|')
[void]$sb.AppendLine(('| Identical results | {0:N0} |' -f $c.S))
[void]$sb.AppendLine(('| - of them with a find | {0:N0} |' -f $withFinds))
[void]$sb.AppendLine(('| - of them partly checked (both engines) | {0:N0} |' -f $partly))
[void]$sb.AppendLine(('| - of them unreadable (both engines) | {0:N0} |' -f $unread))
[void]$sb.AppendLine(('| **Different** | **{0:N0}** |' -f ($c.D+$c.Un)))
[void]$sb.AppendLine(('| Old engine not steady (new steady) | {0:N0} |' -f $c.Uo))
[void]$sb.AppendLine(('| Changed while compared | {0:N0} |' -f $c.C))
[void]$sb.AppendLine(('| Skipped as YUMRAM skips them ({0}) | {1:N0} |' -f ((@($skip.Keys | Sort-Object | ForEach-Object { '{0} {1:N0}' -f $_,$skip[$_] })) -join ', '),$c.X))
[void]$sb.AppendLine(('| Not compared (tool error) | {0:N0} |' -f $c.E))
[void]$sb.AppendLine(('| Not reached yet | {0:N0} |' -f $missing))
[void]$sb.AppendLine('')
if($msOld -gt 0){ [void]$sb.AppendLine(('Time on the files with identical results (one worker each, summed): old {0:N0} s, new {1:N0} s - the new engine took {2:P0} of the old time.' -f ($msOld/1000),($msNew/1000),($msNew/[double]$msOld))); [void]$sb.AppendLine('') }
if($diffs.Count){ [void]$sb.AppendLine('### Different'); [void]$sb.AppendLine(''); foreach($d in $diffs){ [void]$sb.AppendLine($d) }; [void]$sb.AppendLine('') }
if($other.Count){ [void]$sb.AppendLine('### Not counted as a difference'); [void]$sb.AppendLine(''); foreach($d in ($other | Select-Object -First 500)){ [void]$sb.AppendLine($d) }; if($other.Count -gt 500){ [void]$sb.AppendLine(('- ... and {0:N0} more' -f ($other.Count-500))) }; [void]$sb.AppendLine('') }
$verdict=$(if($c.D+$c.Un -gt 0){'DIFFERENT: the engines did not find the same things.'}elseif($missing -gt 0){'NOT FINISHED: run the same command again to continue.'}else{'IDENTICAL: both engines found exactly the same things in every compared file.'})
[void]$sb.AppendLine($verdict)
[IO.File]::WriteAllText($sumFile,$sb.ToString(),$utf8)
[Console]::Out.WriteLine(''); [Console]::Out.WriteLine($sb.ToString()); [Console]::Out.WriteLine('Summary: '+$sumFile)
if($c.D+$c.Un -gt 0){ exit 1 }
if($missing -gt 0 -or -not $complete){ exit 2 }
exit 0
