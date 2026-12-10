#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.28.4 (GitHub #11): a reproducible speed check for YUMRAM's scanner. Read only - it scans, it never moves anything.
  Runs the same folders three ways with the same engine and threat database:
    1. one worker thread                (how 5.28.3 and earlier scanned: one file at a time),
    2. the normal worker count          (5.28.4: several cores; this run also fills the clean-file memory),
    3. again with the clean-file memory (5.28.4: unchanged clean files are not read again),
  and reports files, seconds, files per second, peak memory and whether all three found exactly the same things.
  Each run's line is printed (and added to -Out) as soon as it finishes, with a progress line every 30 seconds.
  Usage: Tools\Measure-ScanSpeed.ps1 [-Folder <path>...] [-MaxFiles <n>] [-Out <file.md>]
  Default folders: Windows\System32 and Program Files - every Windows PC has them, so results compare across PCs.
  They hold tens of thousands of files, so an evenly spread sample of -MaxFiles (default 4000, sorted by path, every
  n-th file) is scanned; -MaxFiles 0 scans everything (hours on one worker).
#>
param([string[]]$Folder=@((Join-Path $env:windir 'System32'),$env:ProgramFiles),[int]$MaxFiles=4000,[string]$Out='')
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
$Folder=@($Folder | Where-Object { $_ -and [IO.Directory]::Exists($_) })
if(-not $Folder.Count){ throw 'None of the folders exist.' }
$e=Initialize-YumScanEngine
$ti=$null; try{ $ti=Get-YumThreatDbInfo }catch{}
$targets=[string[]]$Folder
if($MaxFiles -gt 0){
    $all=New-Object Collections.Generic.List[string]
    foreach($d in $Folder){ try{ foreach($f in [IO.Directory]::EnumerateFiles($d,'*',[IO.SearchOption]::AllDirectories)){ $all.Add($f) } }catch{ foreach($f in @(Get-ChildItem -LiteralPath $d -File -Recurse -Force -ErrorAction SilentlyContinue)){ $all.Add($f.FullName) } } }
    $all.Sort([StringComparer]::OrdinalIgnoreCase)
    if($all.Count -gt $MaxFiles){ $step=$all.Count/$MaxFiles; $targets=[string[]]@(for($i=0;$i -lt $MaxFiles;$i++){ $all[[int][Math]::Floor($i*$step)] }) } else { $targets=$all.ToArray() }
}
$cache=Join-Path $env:TEMP ('yum-speed-'+[guid]::NewGuid().ToString('N')+'.bin')
function Write-SpeedLine([string]$Text){
    [Console]::Out.WriteLine($Text)
    if($Out){ [IO.File]::AppendAllText($Out,$Text+"`r`n",(New-Object Text.UTF8Encoding $false)) }
}
function Invoke-SpeedRun([string]$Label,[int]$Threads,[bool]$UseCache){
    $e.ScanThreads=$Threads
    if($UseCache){ $e.LoadCleanCache($cache,'speed') } else { $e.ForgetCleanCache() }
    for($i=0;$i -lt $e.PhaseTicks.Length;$i++){ $e.PhaseTicks[$i]=0 }
    $s=[hashtable]::Synchronized(@{Files=0;Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
    [GC]::Collect(); $p=[Diagnostics.Process]::GetCurrentProcess(); $p.Refresh(); $mem0=$p.PrivateMemorySize64
    $peak=$mem0; $sw=[Diagnostics.Stopwatch]::StartNew(); $next=30
    $job=[powershell]::Create(); [void]$job.AddScript({ param($E,$T,$S) $E.ScanTree([string[]]$T,$S,[string[]]@()) }).AddArgument($e).AddArgument($targets).AddArgument($s)
    $h=$job.BeginInvoke()
    while(-not $h.IsCompleted){
        Start-Sleep -Milliseconds 250; $p.Refresh(); if($p.PrivateMemorySize64 -gt $peak){ $peak=$p.PrivateMemorySize64 }
        if($sw.Elapsed.TotalSeconds -ge $next){ $next+=30; [Console]::Out.WriteLine(('  ... {0}: {1:N0} files after {2:N0} s' -f $Label,[int]$s.Files,$sw.Elapsed.TotalSeconds)) }
    }
    $job.EndInvoke($h); $job.Dispose(); $sw.Stop()
    if($UseCache){ $e.SaveCleanCache($cache) }
    $finds=@($s.Found | ForEach-Object { '{0}|{1}' -f $_.Path,$_.Threat } | Sort-Object -Unique)
    $r=[pscustomobject]@{Threads=$Threads;Cache=$UseCache;Files=[int]$s.Files;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1);PerSecond=[math]::Round([int]$s.Files/[math]::Max(0.1,$sw.Elapsed.TotalSeconds),0);PeakExtraMB=[math]::Round(($peak-$mem0)/1MB,0);Phases=@($e.PhaseTicks | ForEach-Object { [math]::Round($_/[Diagnostics.Stopwatch]::Frequency,1) });Finds=$finds;Partly=[int]$e.PartlyRead;Unreadable=[int]$e.Errors;FromCache=[int]$e.CleanSkipped}
    Write-SpeedLine ('| {0} | {1:N0} | {2} | {3:N0} | {4:N0} MB | {5:N0} | {6:N0} | {7:N0} |' -f $Label,$r.Files,$r.Seconds,$r.PerSecond,$r.PeakExtraMB,$r.Partly,$r.Unreadable,$r.FromCache)
    return $r
}
try{
    $normal=[Math]::Max(1,[Math]::Min([Environment]::ProcessorCount-1,8))
    $cpu=''; try{ $cpu=[string](Get-CimInstance Win32_Processor | Select-Object -First 1).Name }catch{}
    Write-SpeedLine ('## Scan speed {0:yyyy-MM-dd} - YUMRAM {1}' -f (Get-Date),[string]$script:Yum.Config.Version)
    Write-SpeedLine ''
    Write-SpeedLine ('PC: {0}, {1} logical processors, {2:N0} GB RAM. Threat database {3}: {4:N0} rules, {5:N0} fingerprints.' -f $cpu.Trim(),[Environment]::ProcessorCount,((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB),$(if($ti){$ti.Version}else{'(none)'}),$e.RuleCount,$e.HashCount)
    Write-SpeedLine ('Folders: {0} - {1:N0} files{2}' -f ($Folder -join '; '),$targets.Count,$(if($MaxFiles -gt 0 -and $targets.Count -ge $MaxFiles){' (evenly spread sample)'}else{''}))
    Write-SpeedLine ''
    Write-SpeedLine '| Run | Files | Seconds | Files/s | Peak extra memory | Partly checked | Unreadable | Taken from clean-file memory |'
    Write-SpeedLine '|---|---|---|---|---|---|---|---|'
    $r1=Invoke-SpeedRun -Label '1 worker' -Threads 1 -UseCache $false
    $r2=Invoke-SpeedRun -Label ('{0} workers' -f $normal) -Threads $normal -UseCache $true    # starts empty, fills the clean-file memory
    $r3=Invoke-SpeedRun -Label ('{0} workers, repeat scan' -f $normal) -Threads $normal -UseCache $true
    $same=((($r1.Finds) -join "`n") -eq (($r2.Finds) -join "`n")) -and ((($r2.Finds) -join "`n") -eq (($r3.Finds) -join "`n"))
    Write-SpeedLine ''
    Write-SpeedLine ('Same findings in all three runs: {0} ({1} find(s)). Speed-up: {2:N1}x with {3} workers, {4:N1}x on a repeat scan.' -f $(if($same){'yes'}else{'NO'}),$r1.Finds.Count,($r1.Seconds/[math]::Max(0.1,$r2.Seconds)),$normal,($r1.Seconds/[math]::Max(0.1,$r3.Seconds)))
    Write-SpeedLine ('Pattern-check time on 1 worker (seconds): anchor pass {0}, short pieces {1}, regexes near their anchor {2}, regexes with no anchor {3}, rule conditions {4}.' -f $r1.Phases[0],$r1.Phases[1],$r1.Phases[2],$r1.Phases[3],$r1.Phases[4])
    Write-SpeedLine ''
    if(-not $same){ exit 1 }
} finally { Remove-Item -LiteralPath $cache -Force -ErrorAction SilentlyContinue }
