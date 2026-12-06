#requires -Version 5.1
<#
Runs every YUMRAM test in its own Windows PowerShell 5.1 process (tests dot-source modules and
set $script: state, so they must not share a session). Restores config.json afterwards because
some tests call Initialize-YumConfig, which rewrites it.

Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File Tests\Run-AllTests.ps1
Exit code 0 = all passed.
#>
param([int]$TimeoutSeconds=120,[int]$Parallel=0)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$config=Join-Path $root 'config.json'
$configBackup=$null
if(Test-Path -LiteralPath $config){$configBackup=[IO.File]::ReadAllBytes($config)}
$results=New-Object System.Collections.Generic.List[object]
$allSw=[Diagnostics.Stopwatch]::StartNew()
# 5.27.6: tests run several at a time (each still in its own process). Tests that measure speed, memory or the CPU,
# drive real Windows state, or share files in the repo run alone afterwards, so a busy PC cannot make them flaky.
if($Parallel -le 0){ $Parallel=[Math]::Max(1,[Math]::Min(6,[Environment]::ProcessorCount-1)) }
$serialPattern='^(Research|Responsiveness|Stability|Retention|Ram|Vram|Cpu|Uninstaller|Startup|TrayIcon|Preflight|Smoke|Static|Telemetry|Intelligence|Reclaim|Memory|Performance|Gui|Ui|Full)'
function Start-YumTestProcess($test){
    $out=[IO.Path]::GetTempFileName();$err=[IO.Path]::GetTempFileName()
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $test.FullName))
    if($test.Name -eq 'Preflight.ps1'){$a+=@('-Root',('"{0}"' -f $root))}
    $p=Start-Process powershell.exe -ArgumentList $a -RedirectStandardOutput $out -RedirectStandardError $err -PassThru -WindowStyle Hidden
    $null=$p.Handle  # cache the handle now, or ExitCode is null after a timed wait
    return [pscustomobject]@{Test=$test;P=$p;Out=$out;Err=$err;Sw=[Diagnostics.Stopwatch]::StartNew()}
}
try {
    $tests=@(Get-ChildItem -LiteralPath $PSScriptRoot -Filter *.ps1 | Where-Object { $_.Name -ne 'Run-AllTests.ps1' } | Sort-Object Name)
    $pool=@($tests | Where-Object { $_.BaseName -notmatch $serialPattern }); $alone=@($tests | Where-Object { $_.BaseName -match $serialPattern })
    $queue=New-Object System.Collections.Generic.Queue[object]; foreach($t in $pool){ $queue.Enqueue($t) }
    $running=New-Object System.Collections.Generic.List[object]; $done=New-Object System.Collections.Generic.List[object]
    while($queue.Count -or $running.Count){
        while($queue.Count -and $running.Count -lt $Parallel){ $running.Add((Start-YumTestProcess $queue.Dequeue())) }
        foreach($r in $running.ToArray()){
            $timedOut=($r.Sw.Elapsed.TotalSeconds -gt $TimeoutSeconds)
            if($r.P.HasExited -or $timedOut){ if(-not $r.P.HasExited){ try{$r.P.Kill()}catch{} }; $r | Add-Member -NotePropertyName Code -NotePropertyValue $(if($timedOut -and -not $r.P.HasExited){'TIMEOUT'}else{$r.P.ExitCode}) -Force; $r.Sw.Stop(); [void]$running.Remove($r); $done.Add($r) }
        }
        Start-Sleep -Milliseconds 100
    }
    foreach($t in $alone){
        $r=Start-YumTestProcess $t
        if(-not $r.P.WaitForExit($TimeoutSeconds*1000)){try{$r.P.Kill()}catch{};$code='TIMEOUT'}else{$code=$r.P.ExitCode}
        $r.Sw.Stop(); $r | Add-Member -NotePropertyName Code -NotePropertyValue $code -Force; $done.Add($r)
    }
    foreach($r in ($done.ToArray() | Sort-Object { $_.Test.Name })){
        $test=$r.Test; $out=$r.Out; $err=$r.Err; $code=$r.Code; $sw=$r.Sw
        # Windows PowerShell writes progress records to stderr as CLIXML even on success; keep only real error text.
        $stderr=''; for($try=0;$try -lt 10;$try++){ try{ $fs=New-Object IO.FileStream($err,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); try{ $stderr=(New-Object IO.StreamReader($fs)).ReadToEnd().Trim() }finally{$fs.Dispose()}; break }catch{ Start-Sleep -Milliseconds 300 } }
        if($stderr.StartsWith('#< CLIXML')){
            $stderr=(([regex]::Matches($stderr,'<S S="Error">(.*?)</S>') | ForEach-Object { $_.Groups[1].Value -replace '_x000D__x000A_',' ' }) -join ' ').Trim()
        }
        $stdout=''; for($try=0;$try -lt 10;$try++){ try{ $fs=New-Object IO.FileStream($out,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); try{ $stdout=(New-Object IO.StreamReader($fs)).ReadToEnd().Trim() }finally{$fs.Dispose()}; break }catch{ Start-Sleep -Milliseconds 300 } }
        Remove-Item -LiteralPath $out,$err -Force -ErrorAction SilentlyContinue
        $passed=($code -eq 0 -and [string]::IsNullOrWhiteSpace($stderr))
        $detail=if($passed){($stdout -split "`r?`n")[-1]}else{(($stderr,$stdout) -join ' ') -replace '\s+',' '}
        $results.Add([pscustomobject]@{Result=if($passed){'PASS'}else{'FAIL'};Test=$test.BaseName;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1);Detail=$detail.Substring(0,[math]::Min(160,$detail.Length))})
    }
} finally {
    if($null -ne $configBackup){[IO.File]::WriteAllBytes($config,$configBackup)}
    foreach($junk in 'research-live-results.json','research-live-results.tmp','Tests\tmp-intelligence-db.json'){Remove-Item -LiteralPath (Join-Path $root $junk) -Force -ErrorAction SilentlyContinue}
}
$results | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Write-Host
$failed=@($results | Where-Object Result -eq 'FAIL').Count
Write-Host ('{0} passed, {1} failed, {2} total in {3:N0} s ({4} at a time).' -f ($results.Count-$failed),$failed,$results.Count,$allSw.Elapsed.TotalSeconds,$Parallel)
exit $(if($failed -eq 0){0}else{1})
