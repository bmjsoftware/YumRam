#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# D-041 (CEO, 5.29.3), README: "Nothing is closed and nothing is lost; the program pages back in what it needs." and, about
# Deep reclaim as administrator, "Nothing is lost". Tests\promises.txt names this test.
# A program of this test keeps 180 MB of numbers in memory that are nowhere else. Its memory is really taken back, the way
# automatic care and Free RAM do it; then the program itself says whether every number is still there.
# On GitHub's machines (administrator) the step of Deep reclaim that empties every program's memory comes after that.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repo=Split-Path -Parent $PSScriptRoot
. (Join-Path $repo 'App\Bootstrap.ps1'); Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('yum-keep-'+[guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($tmp)
$body=@'
param([string]$Dir)
$b=New-Object byte[] (180MB); (New-Object Random 41).NextBytes($b); $h=[Security.Cryptography.SHA256]::Create()
function Say([string]$Name){ [IO.File]::WriteAllText((Join-Path $Dir ($Name+'.tmp')),[BitConverter]::ToString($h.ComputeHash($b))); [IO.File]::Move((Join-Path $Dir ($Name+'.tmp')),(Join-Path $Dir $Name)) }
Say 'first'
for($i=0;$i -lt 1200;$i++){ foreach($n in 1,2){ if([IO.File]::Exists((Join-Path $Dir "ask$n")) -and -not [IO.File]::Exists((Join-Path $Dir "answer$n"))){ Say "answer$n" } }; if([IO.File]::Exists((Join-Path $Dir 'end'))){ break }; Start-Sleep -Milliseconds 100 }
'@
$file=Join-Path $tmp 'keeps.ps1'; [IO.File]::WriteAllText($file,$body,(New-Object Text.UTF8Encoding $true)); $p=$null
function Wait-File([string]$Name){ $f=Join-Path $tmp $Name; for($i=0;$i -lt 600;$i++){ if([IO.File]::Exists($f)){ return [IO.File]::ReadAllText($f) }; if($p.HasExited){ break }; Start-Sleep -Milliseconds 100 }; throw "FAIL: the test's program gave no answer ($Name)." }
try{
    $p=Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$file`"",'-Dir',"`"$tmp`"" -WindowStyle Hidden -PassThru; $null=$p.Handle
    $first=Wait-File 'first'
    # ---- the way automatic care and Free RAM take memory back
    $q=[Diagnostics.Process]::GetProcessById($p.Id); $r=Invoke-YumEmptyWorkingSet -Process $q
    Assert-That ($r.Success -and $r.Reduced -gt 150MB) ('The memory was really taken back ({0:N0} MB).' -f ($r.Reduced/1MB))
    $took=$r.Reduced/1MB; [IO.File]::WriteAllText((Join-Path $tmp 'ask1'),''); $again=Wait-File 'answer1'
    Assert-That ($again -ceq $first -and -not $p.HasExited) 'Nothing is closed and nothing is lost when memory is taken back.'
    $q.Refresh(); Assert-That ($q.WorkingSet64 -gt 150MB) ('The program got back what it needs ({0:N0} MB).' -f ($q.WorkingSet64/1MB))
    # ---- Deep reclaim's step for every program at once
    $deep='not here (GitHub only)'
    if($env:GITHUB_ACTIONS -eq 'true' -and (Test-YumIsElevated)){
        $q.Refresh(); $before=$q.WorkingSet64; $r=Invoke-YumNativeMemoryCommand -Command EmptyWorkingSets; Assert-That ([bool]$r.Success) ('Windows emptied every program''s memory: {0}' -f $r.Reason)
        $q.Refresh(); Assert-That ($before-$q.WorkingSet64 -gt 100MB) ('This program''s too ({0:N0} MB).' -f (($before-$q.WorkingSet64)/1MB))
        [IO.File]::WriteAllText((Join-Path $tmp 'ask2'),''); $again=Wait-File 'answer2'
        Assert-That ($again -ceq $first -and -not $p.HasExited) 'Nothing is lost when Deep reclaim empties every program''s memory.'; $deep='same'
    }
    Write-Host ('PASS: TrimKeepsDataTest ({0:N0} MB taken back, every byte the same; Deep: {1})' -f $took,$deep)
}finally{
    try{ [IO.File]::WriteAllText((Join-Path $tmp 'end'),'') }catch{}
    if($p -and -not $p.WaitForExit(5000)){ $p.Kill(); [void]$p.WaitForExit(5000) }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
