#requires -Version 5.1
# QA, 22 Dec 2026 (line 121, D-042): the corrected Quick scan must leave Windows' sign-in program (lsass), protected programs and
# other accounts' programs alone. GITHUB'S MACHINES ONLY. It stops at once anywhere else.
# Windows itself records who asks for the right to read lsass (its own audit setting, switched on for this throwaway machine).
#  control  a helper asks for that right and gives it back at once: open, close, nothing is read. Windows must record it.
#  scan     YUMRAM's own memory scan (corrected code) over all running programs. Windows must record nothing.
#  looks    YUMRAM's looks for program files, and trimming a program of the test. Windows must record nothing.
# Nothing from any program's memory is printed, kept or sent. The 5.29.0 scan is NOT run here: it would read lsass.
param([string]$App,[Parameter(Mandatory=$true)][string]$Out,[string]$Part='')
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or (-not (Test-Path 'D:\a') -and -not (Test-Path 'C:\a'))){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null
function Say([string]$T){ Write-Output ('[{0:HH:mm:ss}] {1}' -f (Get-Date).ToUniversalTime(),$T) }

if($Part -eq 'control'){
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class QaOpen { [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(int a, bool i, int p); [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h); public static int Ask(int a, int p){ IntPtr h=OpenProcess(a,false,p); if(h==IntPtr.Zero) return Marshal.GetLastWin32Error(); CloseHandle(h); return 0; } }'
    $l=@(Get-Process -Name lsass)[0].Id
    Say ('control: Windows answers 0x0410 on lsass with {0} (0 = allowed, closed again at once, nothing read)' -f [QaOpen]::Ask(0x0410,$l)); exit 0
}
if($Part -in 'scan','looks'){
    . (Join-Path $App 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
}
if($Part -eq 'scan'){
    Initialize-YumScanEngineType
    $e=New-Object YumScan.Engine; $e.LoadRulesText('rule QaNever { strings: $a = "QA-THIS-TEXT-IS-NOWHERE-7f1c" condition: $a and filesize < 1 }','qa.yar')
    $may=@(); $not=0
    foreach($p in [Diagnostics.Process]::GetProcesses()){ if([YumScan.Engine]::MemoryAllowed([int]$p.Id)){ $may+=$p.ProcessName }else{ $not++ } }
    Say ('scan: the rule lets {0} programs be read, {1} not. Allowed names: {2}' -f $may.Count,$not,(($may | Sort-Object -Unique) -join ', '))
    foreach($n in 'lsass','services','winlogon','csrss','wininit','smss','MsMpEng','dwm','explorer'){ $q=@(Get-Process -Name $n -ErrorAction SilentlyContinue); Say ('scan: {0}: {1}' -f $n,$(if(-not $q.Count){'not running here'}elseif(@($q | Where-Object { [YumScan.Engine]::MemoryAllowed([int]$_.Id) }).Count){'MAY BE READ'}else{'left alone'})) }
    $sw=[Diagnostics.Stopwatch]::StartNew(); $f=@($e.ScanMemory(@{Cancel=$false}))
    Say ('scan: done in {0:N0} s: {1} programs checked, {2} left alone, {3:N0} MB, finds: {4}' -f $sw.Elapsed.TotalSeconds,$e.MemoryProcesses,$e.MemoryLeftAlone,($e.MemoryBytes/1MB),$f.Count)
    if($e.MemoryProcesses -lt 1 -or $e.MemoryBytes -lt 1){ Say 'scan: NOTHING was checked at all'; exit 3 }
    exit 0
}
if($Part -eq 'looks'){
    foreach($c in 'Get-YumScannerProcessRows','Get-YumIdleProcesses','Get-YumNetworkExposure','Get-YumStartupApps','Get-YumFastReclaimCandidates'){
        try{ $n=@(& $c).Count; Say ('looks: {0} ran, {1} lines' -f $c,$n) }catch{ Say ('looks: NOTE {0} did not run: {1}' -f $c,$_.Exception.Message) }
    }
    $e=@([Diagnostics.Process]::GetProcesses()); $with=0; foreach($p in $e){ if([YumRamProcActivity]::ImagePath([int]$p.Id)){ $with++ } }; Say ('looks: file found for {0} of {1} programs' -f $with,$e.Count)
    $child=Start-Process powershell.exe -ArgumentList '-NoProfile','-Command','$x=New-Object byte[] 150MB; for($i=0;$i -lt $x.Length;$i+=4096){$x[$i]=1}; Start-Sleep 90; $x[0]' -WindowStyle Hidden -PassThru
    Start-Sleep 12; $child.Refresh(); $b=$child.WorkingSet64; $r=[YumRamWorkingSet]::Empty([int]$child.Id); Start-Sleep 1; $child.Refresh(); $a=$child.WorkingSet64
    Say ('looks: trimming a program of the test: answer {0} (0 = done), {1:N0} MB before, {2:N0} MB after' -f $r,($b/1MB),($a/1MB)); $child.Kill()
    if($r -ne 0 -or $a -ge $b/2){ exit 4 }
    exit 0
}

# ---- the test itself
$os=Get-CimInstance Win32_OperatingSystem; $adm=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Say ('Machine: {0} build {1}; administrator: {2}; app commit {3}' -f $os.Caption,$os.BuildNumber,$adm,$env:APP_COMMIT)
foreach($g in '{0CCE921F-69AE-11D9-BED3-505054503030}','{0CCE9223-69AE-11D9-BED3-505054503030}'){ $o=& auditpol.exe /set /subcategory:$g /success:enable /failure:enable; Say ('Windows'' own record switched on ({0}): exit {1}' -f $g,$LASTEXITCODE) }
$fail=0; $counts=@{}
function Run-Part([string]$Name){
    $o=Join-Path $Out "$Name.txt"; $er=Join-Path $Out "$Name.err.txt"; $t0=Get-Date
    $p=Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -App "{1}" -Out "{2}" -Part {3}' -f $PSCommandPath,$App,$Out,$Name) -PassThru -RedirectStandardOutput $o -RedirectStandardError $er -WindowStyle Hidden; $null=$p.Handle
    if(-not $p.WaitForExit(420000)){ $p.Kill(); Say ("NOTE $Name did not end in 7 minutes: no result"); $script:fail++; return }
    Start-Sleep 6
    foreach($l in [IO.File]::ReadAllLines($o)){ Write-Output $l }; foreach($l in @([IO.File]::ReadAllLines($er) | Select-Object -First 8)){ Write-Output ('   error text: '+$l) }
    $hex='0x{0:x}' -f $p.Id; $hits=@(); $masks=@{}; $all=0
    foreach($ev in @(Get-WinEvent -FilterHashtable @{LogName='Security';Id=4656,4663;StartTime=$t0} -ErrorAction SilentlyContinue)){
        $d=@{}; foreach($x in ([xml]$ev.ToXml()).Event.EventData.Data){ $d[[string]$x.Name]=[string]$x.'#text' }
        if($d['ProcessId'] -ne $hex){ continue }; $all++
        if($d['ObjectName'] -match '\\lsass\.exe$'){ $hits+=$ev; $masks[('{0} {1}' -f $ev.Id,$d['AccessMask'])]=1 }
    }
    $script:counts[$Name]=$hits.Count
    Say ('{0}: exit {1}; Windows recorded {2} time(s) that it asked to read lsass {3}(all its records: {4})' -f $Name,$p.ExitCode,$hits.Count,$(if($masks.Count){'['+(($masks.Keys | Sort-Object) -join ', ')+'] '}else{''}),$all)
    if($p.ExitCode -ne 0){ $script:fail++; Say ("FAIL $Name ended with $($p.ExitCode)") }
}
Run-Part control
Run-Part scan
Run-Part looks
Run-Part control
if($counts['control'] -lt 1){ Say 'NO RESULT: Windows did not record the control, so a zero for YUMRAM proves nothing'; exit 5 }
foreach($n in 'scan','looks'){ if(-not $counts.ContainsKey($n)){ Say "NO RESULT for $n" }elseif($counts[$n] -eq 0){ Say "PASS ${n}: Windows recorded the control, and nothing from YUMRAM" }else{ $fail++; Say "FAIL ${n}: YUMRAM asked to read lsass" } }
$d=@(try{ Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -ge (Get-Date).AddMinutes(-20) } }catch{}); Say ('Defender finds during the test: {0}' -f $d.Count)
Say ('SUMMARY: {0} fault(s)' -f $fail); exit $(if($fail){1}else{0})
