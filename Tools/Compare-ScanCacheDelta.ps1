#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
<#
  5.28.9 (GitHub #59): proves on real files that the clean-file memory, kept across a threat-database update, finds
  exactly what a fresh full scan finds. Read only - it scans, it never moves anything; its memory file is a temp file.
    1. a full scan with the OLD database, which fills the clean-file memory;
    2. the same again (the memory: unchanged clean files are not read) - skipped with -SkipRepeat;
    3. a scan with the NEW database and that memory: remembered files are checked only against the new rules and hashes;
    4. a fresh full scan with the NEW database and no memory;
  then compares 3 with 4 both ways and exits 1 on any difference. A difference in a file that changed on disk after
  run 3 started is listed separately and not counted (the file itself changed, not the result).
  Usage: Tools\Compare-ScanCacheDelta.ps1 -Folder <path>... [-OldDb <folder or file>...] [-NewDb <folder or file>...]
           [-MaxFiles <n>] [-Threads <n>] [-SkipRepeat] [-KeepRegexBudget] [-Out <file.md>]
  -OldDb / -NewDb: threat-database folders (a folder with yumram-threat-db.json is read the way YUMRAM reads its
  database), rule folders (every .yar/.yara/.hsb/.hdb file and switched-off list in it) or single files. Default: the
  database before the last update (<settings>\threat-db.previous) and the current one (<settings>\threat-db), each with
  YUMRAM's own rules (Core\Rules) - exactly what YUMRAM scans with.
  -MaxFiles: an evenly spread sample (sorted by path, every n-th file); 0 (default) = every file.
  The regex time budget is lifted in all runs: on a busy PC it can cut a file short in one run and not in another,
  which would be a difference of timing, not of the memory. -KeepRegexBudget keeps it (speed as YUMRAM scans).
#>
param([Parameter(Mandatory=$true)][string[]]$Folder,[string[]]$OldDb=@(),[string[]]$NewDb=@(),[int]$MaxFiles=0,[int]$Threads=0,[switch]$SkipRepeat,[switch]$KeepRegexBudget,[string]$Out='')
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
Initialize-YumScanEngineType
# "a,b" or "a;b" as one argument (powershell -File passes a list as one text) is a list, unless that is a real path.
function Split-DeltaCompareList([string[]]$List){ return @($List | ForEach-Object { if([IO.File]::Exists($_) -or [IO.Directory]::Exists($_)){ $_ } else { $_ -split '[;,]' } } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$Folder=Split-DeltaCompareList $Folder; $OldDb=Split-DeltaCompareList $OldDb; $NewDb=Split-DeltaCompareList $NewDb
$own=Join-Path $repoRoot 'Core\Rules'
if(-not $OldDb.Count){ $OldDb=@((Join-Path $script:Yum.ConfigDirectory 'threat-db.previous'),$own) }
if(-not $NewDb.Count){ $NewDb=@((Join-Path $script:Yum.ConfigDirectory 'threat-db'),$own) }
$Folder=@($Folder | Where-Object { $_ -and [IO.Directory]::Exists($_) })
if(-not $Folder.Count){ throw 'None of the folders exist.' }

function Write-DeltaCompareLine([string]$Text){
    [Console]::Out.WriteLine($Text)
    if($Out){ [IO.File]::AppendAllText($Out,$Text+"`r`n",(New-Object Text.UTF8Encoding $false)) }
}
function New-DeltaCompareEngine([string[]]$Paths){
    $files=New-Object Collections.Generic.List[IO.FileInfo]
    foreach($p in $Paths){
        if([IO.File]::Exists($p)){ $files.Add((Get-Item -LiteralPath $p)) }
        elseif([IO.Directory]::Exists($p)){
            if([IO.File]::Exists((Join-Path $p 'yumram-threat-db.json'))){
                foreach($f in @(Get-ChildItem -LiteralPath $p -File | Where-Object { ($_.Name -match '^yumram_.+\.(yar|yara|hsb|hdb)$' -and $_.Name -ne 'yumram_own.yar') -or $_.Name -eq 'yumram_disabled.txt' })){ $files.Add($f) }
            }else{
                foreach($f in @(Get-ChildItem -LiteralPath $p -File -Recurse | Where-Object { $_.Extension -in '.yar','.yara','.hsb','.hdb' -or $_.Name -in 'yumram-false-alarms.txt','yumram_disabled.txt' })){ $files.Add($f) }
            }
        }else{ throw ('Not found: {0}' -f $p) }
    }
    $e=New-Object YumScan.Engine
    foreach($f in $files){
        if($f.Name -in 'yumram_disabled.txt','yumram-false-alarms.txt'){ $e.LoadDisabledFile($f.FullName) } elseif($f.Extension -in '.hsb','.hdb'){ $e.LoadHashFile($f.FullName) } else { $e.LoadRulesFile($f.FullName) }
    }
    if(-not $KeepRegexBudget){ $e.RegexBudgetMs=600000 }; $e.ScanThreads=$Threads
    return $e
}
$targets=[string[]]$Folder
if($MaxFiles -gt 0){
    $all=New-Object Collections.Generic.List[string]
    # Folder by folder: one folder that cannot be opened (access denied) skips only itself. Links are not followed.
    $stack=New-Object Collections.Generic.Stack[string]; foreach($d in $Folder){ $stack.Push($d) }
    while($stack.Count){
        $d=$stack.Pop()
        try{ foreach($f in [IO.Directory]::EnumerateFiles($d)){ $all.Add($f) } }catch{}
        try{ foreach($s in [IO.Directory]::EnumerateDirectories($d)){ if(([IO.File]::GetAttributes($s) -band [IO.FileAttributes]::ReparsePoint) -eq 0){ $stack.Push($s) } } }catch{}
    }
    $all.Sort([StringComparer]::OrdinalIgnoreCase)
    if($all.Count -gt $MaxFiles){ $step=$all.Count/$MaxFiles; $targets=[string[]]@(for($i=0;$i -lt $MaxFiles;$i++){ $all[[int][Math]::Floor($i*$step)] }) } else { $targets=$all.ToArray() }
}
$cache=Join-Path $env:TEMP ('yum-delta-compare-'+[guid]::NewGuid().ToString('N')+'.bin')
function Invoke-DeltaCompareRun([string]$Label,$Engine,[bool]$UseCache){
    if($UseCache){ $Engine.LoadCleanCache($cache,'compare') } else { $Engine.ForgetCleanCache() }
    $s=[hashtable]::Synchronized(@{Files=0;Cancel=$false;Found=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))})
    $sw=[Diagnostics.Stopwatch]::StartNew(); $next=60
    $job=[powershell]::Create(); [void]$job.AddScript({ param($E,$T,$S) $E.ScanTree([string[]]$T,$S,[string[]]@()) }).AddArgument($Engine).AddArgument($targets).AddArgument($s)
    $h=$job.BeginInvoke()
    while(-not $h.IsCompleted){
        Start-Sleep -Milliseconds 250
        if($sw.Elapsed.TotalSeconds -ge $next){ $next+=60; [Console]::Out.WriteLine(('  ... {0}: {1:N0} files after {2:N0} s' -f $Label,[int]$s.Files,$sw.Elapsed.TotalSeconds)) }
    }
    $job.EndInvoke($h); $job.Dispose(); $sw.Stop()
    if($UseCache){ $Engine.SaveCleanCache($cache) }
    $finds=@($s.Found | ForEach-Object { '{0}|{1}|{2}' -f $_.Path,$_.Threat,$_.Layer } | Sort-Object -Unique)
    $r=[pscustomobject]@{Label=$Label;Files=[int]$s.Files;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1);Finds=$finds;Skipped=[int]$Engine.CleanSkipped;Delta=[int]$Engine.DeltaChecked;HashOnly=[int]$Engine.HashOnlyChecked;Full=[int]$Engine.FullRechecked;Prefix=[int]$Engine.PrefixRechecks;Partly=[int]$Engine.PartlyRead;Unreadable=[int]$Engine.Errors}
    Write-DeltaCompareLine ('| {0} | {1:N0} | {2} | {3:N0} | {4:N0} | {5:N0} | {6:N0} | {7:N0} | {8:N0} | {9:N0} |' -f $Label,$r.Files,$r.Seconds,$r.Finds.Count,$r.Skipped,$r.Delta,$r.HashOnly,$r.Full,$r.Partly,$r.Unreadable)
    return $r
}
try{
    Write-DeltaCompareLine ('## Clean-file memory across a database update {0:yyyy-MM-dd HH:mm} - YUMRAM {1}' -f (Get-Date),[string]$script:Yum.Config.Version)
    Write-DeltaCompareLine ''
    Write-DeltaCompareLine ('Folders: {0} - {1}' -f ($Folder -join '; '),$(if($MaxFiles -gt 0){'{0:N0} files (evenly spread sample)' -f $targets.Count}else{'every file'}))
    $eOld=New-DeltaCompareEngine $OldDb
    Write-DeltaCompareLine ('Old database: {0} - {1:N0} rules, {2:N0} hashes, {3:N0} switched off.' -f ($OldDb -join '; '),$eOld.RuleCount,$eOld.HashCount,$eOld.DisabledCount)
    Write-DeltaCompareLine ''
    Write-DeltaCompareLine '| Run | Files | Seconds | Finds | Not read (memory) | New rules only | New hashes only | In full again | Partly checked | Unreadable |'
    Write-DeltaCompareLine '|---|---|---|---|---|---|---|---|---|---|'
    $r1=Invoke-DeltaCompareRun 'Old database, full scan (fills the memory)' $eOld $true
    if(-not $SkipRepeat){ [void](Invoke-DeltaCompareRun 'Old database again (memory)' $eOld $true) }
    $eOld=$null; [GC]::Collect()
    $eNew=New-DeltaCompareEngine $NewDb
    $started=[DateTime]::UtcNow
    $r3=Invoke-DeltaCompareRun 'New database with the memory' $eNew $true
    $newRules=$eNew.DeltaRuleCount
    $r4=Invoke-DeltaCompareRun 'New database, fresh full scan' $eNew $false
    Write-DeltaCompareLine ''
    Write-DeltaCompareLine ('New database: {0} - {1:N0} rules, {2:N0} hashes, {3:N0} switched off; {4:N0} rule(s) that can report are new or changed for the remembered files.' -f ($NewDb -join '; '),$eNew.RuleCount,$eNew.HashCount,$eNew.DisabledCount,$newRules)
    $missing=@($r4.Finds | Where-Object { $r3.Finds -notcontains $_ }); $extra=@($r3.Finds | Where-Object { $r4.Finds -notcontains $_ })
    $real=New-Object Collections.Generic.List[string]; $moved=New-Object Collections.Generic.List[string]
    foreach($d in @($missing | ForEach-Object { 'missing with the memory: '+$_ })+@($extra | ForEach-Object { 'extra with the memory: '+$_ })){
        $p=(($d -split ': ',2)[1] -split '\|')[0]; $p=($p -split '>',2)[0]; if($p -match '^([A-Za-z]:\\[^:]+):'){ $p=$Matches[1] }
        $changed=$true; try{ $fi=New-Object IO.FileInfo($p); $changed=(-not $fi.Exists) -or $fi.LastWriteTimeUtc -ge $started -or $fi.CreationTimeUtc -ge $started }catch{}
        if($changed){ $moved.Add($d) } else { $real.Add($d) }
    }
    Write-DeltaCompareLine ('Speed: {0:N1}x faster than a fresh full scan with the new database ({1} s instead of {2} s).' -f ($r4.Seconds/[math]::Max(0.1,$r3.Seconds)),$r3.Seconds,$r4.Seconds)
    foreach($m in $moved){ Write-DeltaCompareLine ('- not counted (the file changed on disk during the comparison): {0}' -f $m) }
    foreach($m in $real){ Write-DeltaCompareLine ('- DIFFERENCE: {0}' -f $m) }
    if($real.Count){ Write-DeltaCompareLine ('RESULT: NOT the same - {0} difference(s). Please send this report to BMJ Software.' -f $real.Count); exit 1 }
    Write-DeltaCompareLine ('RESULT: the same - {0:N0} find(s) with the memory and without it.' -f $r4.Finds.Count)
} finally { Remove-Item -LiteralPath $cache -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath ($cache+'.tmp') -Force -ErrorAction SilentlyContinue }
