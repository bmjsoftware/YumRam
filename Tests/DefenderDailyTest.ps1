#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# The daily Microsoft Defender scan of the published versions: every file needs its own "Clean". Made-up answers only;
# nothing is scanned here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script=Join-Path $repoRoot 'Tools\Confirm-DefenderAnswers.ps1'
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$d=Join-Path $env:TEMP ('yumram-daily-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $d | Out-Null
$h='a1'*32; $names=@('5.29.0-YUMRAM.exe','YUMRAM-5.29.0.zip','YUMRAM-Setup-5.29.0.exe')
function Line([string]$Name,[string]$State='Clean',[string]$Threat=''){ return ('Known file {0} (SHA-256 {1}): {2} {3}' -f $Name,$h,$State,$Threat) }   # as Test-DefenderScan.ps1 prints it
function Decide([string[]]$Lines,[int]$ExitCode=0,[int]$Expected=3){
    [IO.File]::WriteAllLines((Join-Path $d 'log.txt'),[string[]](@('Cloud check: reachable','Control eicar.com: Found Virus:DOS/EICAR_Test_File')+$Lines))
    [IO.File]::WriteAllLines((Join-Path $d 'names.txt'),[string[]]$names)
    $eap=$ErrorActionPreference; $ErrorActionPreference='Continue'
    try{ $o=& $ps -NoProfile -ExecutionPolicy Bypass -File $script -Log (Join-Path $d 'log.txt') -ExitCode $ExitCode -FileNames (Join-Path $d 'names.txt') -Expected $Expected 2>&1; $code=$LASTEXITCODE }finally{ $ErrorActionPreference=$eap }
    return [pscustomobject]@{Code=$code;Text=(($o | ForEach-Object { "$_" }) -join "`n")}
}
try{
    $a=Line $names[0]; $b=Line $names[1]; $c=Line $names[2]
    $r=Decide @($a,$b,$c); Assert-That ($r.Code -eq 0 -and $r.Text -match 'all 3 files') ('All clean is green: {0}' -f $r.Text)
    $r=Decide @($a,(Line $names[1] 'Found' 'Trojan:Win32/MadeUp'),$c); Assert-That ($r.Code -eq 1 -and $r.Text -match 'Flagged by Microsoft Defender::YUMRAM-5\.29\.0\.zip: Trojan:Win32/MadeUp' -and $r.Text -notmatch 'Setup') ('One finding is Flagged and names that file: {0}' -f $r.Text)
    $r=Decide @($a,(Line $names[1] 'Found' 'Trojan:Win32/MadeUp')) 1; Assert-That ($r.Code -eq 1) 'A finding still counts when the scan stopped after it.'
    $cases=[ordered]@{
        'one file without an answer'=@(@($a,$b),0,3,'YUMRAM-Setup-5\.29\.0\.exe has 0 answers')
        'one answer twice while another is missing'=@(@($a,$b,$b),0,3,'YUMRAM-Setup-5\.29\.0\.exe has 0 answers')
        'one answer twice'=@(@($a,$b,$b,$c),0,3,'YUMRAM-5\.29\.0\.zip has 2 answers')
        'an unclear answer'=@(@($a,(Line $names[1] 'Error'),$c),0,3,'YUMRAM-5\.29\.0\.zip: Error')
        'a line that cannot be read'=@(@($a,$b,'Known file YUMRAM-Setup-5.29.0.exe'),0,3,'has 0 answers')
        'an answer about another file'=@(@($a,$b,$c,(Line 'other.zip')),0,3,'something else: other\.zip')
        'the scan stopped'=@(@($a,$b,$c),1,3,'exit code 1')
        'no answers at all'=@(@(),1,3,'has 0 answers')
        'fewer files than published'=@(@($a,$b,$c),0,4,'3 files instead of 4')
        'nothing expected'=@(@($a,$b,$c),0,0,'3 files instead of 0')
    }
    foreach($k in $cases.Keys){ $x=$cases[$k]; $r=Decide $x[0] $x[1] $x[2]; Assert-That ($r.Code -eq 2 -and $r.Text -match 'title=Not checked::This is not a finding' -and $r.Text -match $x[3] -and $r.Text -notmatch 'Flagged') ('Not checked - {0}: exit {1}, {2}' -f $k,$r.Code,$r.Text) }
}finally{ Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }

# The line above is really the one the scan prints, and the workflow leaves the decision to the script.
$s=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Test-DefenderScan.ps1'))
Assert-That ($s.Contains("'Known file {0} (SHA-256 {1}): {2} {3}' -f")) 'The scan prints its answers in this form.'
$y=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\defender-daily.yml')).Replace("`r`n","`n")
Assert-That ($y -match 'Confirm-DefenderAnswers\.ps1 -Log \S+ -ExitCode \$code -FileNames \S+ -Expected \$env:EXPECTED\n\s+exit \$LASTEXITCODE\n' -and $y -notmatch 'continue-on-error') 'The script decides, and its answer is the job''s.'
Assert-That ($y -match "os: \[ 'windows-2022', 'windows-2025' \]" -and $y -match '(?m)^  schedule:$' -and $y -notmatch 'contents: write') 'Every day, on both kinds of machine, read-only.'
'DefenderDailyTest passed: every file needs its own "Clean"; a finding is named; anything unclear is "Not checked".'
