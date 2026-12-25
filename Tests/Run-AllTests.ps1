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
function Get-YumTestResult($r){
    $test=$r.Test; $out=$r.Out; $err=$r.Err; $code=$r.Code; $sw=$r.Sw
    # Windows PowerShell writes progress records to stderr as CLIXML even on success; keep only real error text.
    $stderr=''; for($try=0;$try -lt 10;$try++){ try{ $fs=New-Object IO.FileStream($err,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); try{ $stderr=(New-Object IO.StreamReader($fs)).ReadToEnd().Trim() }finally{$fs.Dispose()}; break }catch{ Start-Sleep -Milliseconds 300 } }
    if($stderr.StartsWith('#< CLIXML')){
        $stderr=(([regex]::Matches($stderr,'<S S="Error">(.*?)</S>') | ForEach-Object { $_.Groups[1].Value -replace '_x000D__x000A_',' ' }) -join ' ').Trim()
    }
    $stdout=''; for($try=0;$try -lt 10;$try++){ try{ $fs=New-Object IO.FileStream($out,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); try{ $stdout=(New-Object IO.StreamReader($fs)).ReadToEnd().Trim() }finally{$fs.Dispose()}; break }catch{ Start-Sleep -Milliseconds 300 } }
    Remove-Item -LiteralPath $out,$err -Force -ErrorAction SilentlyContinue
    $passed=($code -eq 0 -and [string]::IsNullOrWhiteSpace($stderr))
    # Cut off: the last lines show where it was.
    if($code -eq 'TIMEOUT' -and $stdout){ $stdout=('stopped after: '+((@($stdout -split "`r?`n") | Select-Object -Last 2) -join ' / ')) }
    $detail=if($passed){($stdout -split "`r?`n")[-1]}else{(($stderr,$stdout) -join ' ') -replace '\s+',' '}
    return ([pscustomobject]@{Result=if($passed){'PASS'}else{'FAIL'};Test=$test.BaseName;Seconds=[math]::Round($sw.Elapsed.TotalSeconds,1);Detail=$detail.Substring(0,[math]::Min(160,$detail.Length))})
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
            if($r.P.HasExited -or $timedOut){ $cut=(-not $r.P.HasExited); if($cut){ try{$r.P.Kill()}catch{} }; $r | Add-Member -NotePropertyName Code -NotePropertyValue $(if($cut){'TIMEOUT'}else{$r.P.ExitCode}) -Force; $r.Sw.Stop(); [void]$running.Remove($r); $done.Add($r) }
        }
        Start-Sleep -Milliseconds 100
    }
    foreach($t in $alone){
        # One line for each test that runs alone, so a run that is cut off shows where it was. A test can ask for more time with
        # a line "# Time limit: 300 s" near its top.
        $limit=$TimeoutSeconds; if((@(Get-Content -LiteralPath $t.FullName -TotalCount 15) -join "`n") -match '(?m)^# Time limit: (\d+) s'){ $limit=[Math]::Max($limit,[int]$Matches[1]) }
        $r=Start-YumTestProcess $t
        if(-not $r.P.WaitForExit($limit*1000)){try{$r.P.Kill()}catch{};$code='TIMEOUT'}else{$code=$r.P.ExitCode}
        Write-Host ('{0:N0} s: {1} ended after {2:N0} s ({3}).' -f $allSw.Elapsed.TotalSeconds,$t.BaseName,$r.Sw.Elapsed.TotalSeconds,$code)
        $r.Sw.Stop(); $r | Add-Member -NotePropertyName Code -NotePropertyValue $code -Force; $done.Add($r)
    }
    # 5.27.7: a test that fails is run once more on its own. Passing then means it is timing-sensitive (flaky) - shown
    # as PASS* with the first failure, so it stays visible without stopping a release; failing twice is a real failure.
    foreach($r in ($done.ToArray() | Sort-Object { $_.Test.Name })){
        $res=Get-YumTestResult $r
        if($res.Result -eq 'FAIL' -and $r.Code -ne 'TIMEOUT'){
            $again=Start-YumTestProcess $r.Test
            if(-not $again.P.WaitForExit([Math]::Max($TimeoutSeconds,300)*1000)){try{$again.P.Kill()}catch{};$c2='TIMEOUT'}else{$c2=$again.P.ExitCode}
            $again.Sw.Stop(); $again | Add-Member -NotePropertyName Code -NotePropertyValue $c2 -Force
            $res2=Get-YumTestResult $again
            if($res2.Result -eq 'PASS'){ $first=$res.Detail; $res=$res2; $res.Result='PASS*'; $res.Detail=('passed on retry; first run: '+$first).Substring(0,[math]::Min(160,('passed on retry; first run: '+$first).Length)) }
        }
        $results.Add($res)
    }
} finally {
    if($null -ne $configBackup){[IO.File]::WriteAllBytes($config,$configBackup)}
    foreach($junk in 'research-live-results.json','research-live-results.tmp','Tests\tmp-intelligence-db.json'){Remove-Item -LiteralPath (Join-Path $root $junk) -Force -ErrorAction SilentlyContinue}
}
$results | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Write-Host
$failed=@($results | Where-Object Result -eq 'FAIL').Count
$flaky=@($results | Where-Object Result -eq 'PASS*').Count
if($flaky){ Write-Host ('{0} test(s) passed only on a second run (PASS*) - timing-sensitive, worth a look.' -f $flaky) }
# On GitHub: the names of what failed, and of what passed only on a second run, as notes on the run's own page, so the
# result can be read without opening the log.
if($env:GITHUB_ACTIONS -eq 'true'){
    try{
        $fn=@($results | Where-Object Result -eq 'FAIL' | ForEach-Object { [string]$_.Test }); $pn=@($results | Where-Object Result -eq 'PASS*' | ForEach-Object { [string]$_.Test })
        for($i=0;$i -lt $fn.Count;$i+=12){ Write-Host ('::error title=Failed tests::{0}' -f (@($fn[$i..([math]::Min($i+11,$fn.Count-1))]) -join ', ')) }
        for($i=0;$i -lt $pn.Count;$i+=12){ Write-Host ('::warning title=Passed on a second run::{0}' -f (@($pn[$i..([math]::Min($i+11,$pn.Count-1))]) -join ', ')) }
        foreach($f in @($results | Where-Object Result -eq 'FAIL' | Select-Object -First 8)){ Write-Host ('::error title={0}::{1}' -f [string]$f.Test,(([string]$f.Detail) -replace '[\r\n%]+',' ')) }
        Write-Host ('::notice title=Full run::{0} passed, {1} failed, {2} on a second run, {3} total' -f ($results.Count-$failed),$failed,$flaky,$results.Count)
    }catch{}
}
Write-Host ('{0} passed, {1} failed, {2} total in {3:N0} s ({4} at a time).' -f ($results.Count-$failed),$failed,$results.Count,$allSw.Elapsed.TotalSeconds,$Parallel)
exit $(if($failed -eq 0){0}else{1})
