#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: a release is scanned with Microsoft Defender before it is published, and a finding stops it. Checks the workflow
# and the script as text; no scan runs here (that needs a throwaway machine: .github\workflows\defender-gate.yml).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$y=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\release.yml')).Replace("`r`n","`n")
$steps=@([regex]::Split($y,"`n      - ") | Select-Object -Skip 1)
$at=-1; for($i=0;$i -lt $steps.Count;$i++){ if($steps[$i] -match 'Test-DefenderScan\.ps1'){ Assert-That ($at -lt 0) 'There is one Defender step, not two.'; $at=$i } }
Assert-That ($at -gt 0 -and $at+1 -lt $steps.Count) 'The release workflow has a Defender step.'
Assert-That ($steps[$at] -notmatch '(?m)^\s*if:' -and $steps[$at] -notmatch 'continue-on-error') 'It always runs, signed or not, and cannot be ignored.'
Assert-That ($steps[$at] -match '-Dir dist -Version \$v' -and $steps[$at] -match 'exit \$LASTEXITCODE') 'It scans the files that get published, and its failure fails the job.'
Assert-That (@($steps[0..$at] | Where-Object { $_ -match 'gh release ' }).Count -eq 0) 'No release is touched before the scan.'

# Three jobs: build, scan on both kinds of machine, draft. The draft is made only after every scan passed, from the same files.
$jobs=@{}; foreach($m in [regex]::Matches($y.Substring($y.IndexOf("`njobs:`n")+6),'(?ms)^  (\w+):\n(.*?)(?=^  \w+:\n|\z)')){ $jobs[$m.Groups[1].Value]=$m.Groups[2].Value }
Assert-That ((@($jobs.Keys | Sort-Object) -join ',') -eq 'build,draft,scan') 'The jobs are build, scan and draft.'
Assert-That ($jobs['scan'] -match "(?m)^    needs: build$" -and $jobs['scan'] -match "os: \[ 'windows-2022', 'windows-2025' \]" -and $jobs['scan'] -match 'runs-on: \$\{\{ matrix\.os \}\}' -and $jobs['scan'] -match 'Test-DefenderScan\.ps1') 'The scan runs on both kinds of machine.'
Assert-That ($jobs['draft'] -match '(?m)^    needs: \[ build, scan \]$' -and $y -notmatch '(?m)^    if:' -and $y -notmatch 'continue-on-error') 'The draft waits for every scan, and no job skips a failure.'
foreach($j in 'scan','draft'){ Assert-That ($jobs[$j] -match 'gh run download \$env:GITHUB_RUN_ID' -and $jobs[$j] -match 'SUMS_HASH: \$\{\{ needs\.build\.outputs\.sums \}\}' -and $jobs[$j] -match 'Confirm-ReleaseFiles\.ps1 -Dir dist' -and $jobs[$j] -notmatch 'Build-Release') ('{0}: uses exactly the built files and builds nothing itself.' -f $j) }
# It never publishes: "latest" and publishing are done by hand.
Assert-That (([regex]::Matches($y,'gh release create')).Count -eq 1 -and $y -match 'gh release create \$env:TAG --draft ') 'A release is only ever made as a draft.'
Assert-That ($y -notmatch 'gh release edit' -and $y -notmatch '--latest' -and $y -notmatch '--prerelease' -and $y -notmatch '--draft=false' -and $y -notmatch 'gh api') 'Nothing here publishes the draft or changes "latest".'
Assert-That ($jobs['draft'] -match 'Confirm-ReleaseFiles\.ps1 -Dir check' -and $jobs['draft'] -match 'is already public') 'The draft is read back, and a published release is never touched.'
Assert-That (([regex]::Matches($y,'contents: write')).Count -eq 1 -and $jobs['draft'] -match 'contents: write') 'Only the draft job may write.'

# The switch that plays "no cloud" is for the gate's own test only.
foreach($f in Get-ChildItem -LiteralPath (Join-Path $repoRoot '.github\workflows') -Filter '*.yml'){
    $t=[IO.File]::ReadAllText($f.FullName).Replace("`r`n","`n")
    if($f.Name -eq 'defender-gate.yml'){ $cut=$t.IndexOf("`n  defender-gate-no-cloud:`n"); Assert-That ($cut -gt 0 -and $t.Substring($cut) -match '-TestCloudUnreachable') 'The no-cloud job uses the test switch.'; $t=$t.Substring(0,$cut) }
    Assert-That ($t -notmatch '(?i)-TestC') ('{0} never uses the test switch.' -f $f.Name)
}

# The check that every job has the same files, with files made here.
$confirm=Join-Path $repoRoot 'Tools\Confirm-ReleaseFiles.ps1'; $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$d=Join-Path $env:TEMP ('yumram-confirm-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $d | Out-Null
function Test-Confirm([string]$Hash){ $eap=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ & $ps -NoProfile -ExecutionPolicy Bypass -File $confirm -Dir $d -Version 9.9.9 -SumsHash $Hash 2>&1 | Out-Null; return ($LASTEXITCODE -eq 0) }finally{ $ErrorActionPreference=$eap } }
try{
    [IO.File]::WriteAllText((Join-Path $d 'YUMRAM-9.9.9.zip'),'zip'); [IO.File]::WriteAllText((Join-Path $d 'YUMRAM-Setup-9.9.9.exe'),'setup')
    $sums=Join-Path $d 'SHA256SUMS.txt'
    [IO.File]::WriteAllLines($sums,@('YUMRAM-9.9.9.zip','YUMRAM-Setup-9.9.9.exe' | ForEach-Object { '{0}  {1}' -f (Get-FileHash -LiteralPath (Join-Path $d $_) -Algorithm SHA256).Hash.ToLowerInvariant(),$_ }))
    $good=(Get-FileHash -LiteralPath $sums -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert-That (Test-Confirm $good) 'The built files pass.'
    Assert-That (-not (Test-Confirm ('0'*64))) 'Another SHA256SUMS.txt is refused.'
    [IO.File]::WriteAllText((Join-Path $d 'more.txt'),'x'); Assert-That (-not (Test-Confirm $good)) 'An extra file is refused.'; Remove-Item -LiteralPath (Join-Path $d 'more.txt')
    [IO.File]::WriteAllText((Join-Path $d 'YUMRAM-Setup-9.9.9.exe'),'other'); Assert-That (-not (Test-Confirm $good)) 'A changed installer is refused.'
    Remove-Item -LiteralPath (Join-Path $d 'YUMRAM-Setup-9.9.9.exe'); Assert-That (-not (Test-Confirm $good)) 'A missing installer is refused.'
}finally{ Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }

$p=Join-Path $repoRoot 'Tools\Test-DefenderScan.ps1'; $s=[IO.File]::ReadAllText($p)
$errs=$null; [void][Management.Automation.Language.Parser]::ParseFile($p,[ref]$null,[ref]$errs); Assert-That (@($errs).Count -eq 0) 'The script parses.'
Assert-That ($s -match 'Remove-MpPreference -ExclusionPath' -and $s -match '-DisableArchiveScanning \$false' -and $s -match "'-SignatureUpdate'") 'Normal settings and new definitions come first.'
Assert-That ($s -match '-ExclusionExtension \$x' -and $s -match '-ExclusionProcess \$x' -and $s -match 'if\(\$maps\.Code -ne 0\)\{ throw') 'Skipped file types and programs are cleared too, and no cloud check means not checked.'
Assert-That ($s -notmatch 'Add-MpPreference' -and $s -notmatch '(?i)-Disable\w+ \$true') 'It only turns protection up: no exclusion is added and nothing is switched off.'
$iTest=$s.IndexOf('https://secure.eicar.org/'); $iScan=$s.IndexOf("@('YUMRAM.exe',`$exe)")
Assert-That ($iTest -gt 0 -and $iScan -gt $iTest) 'The test file must be found before the release is scanned.'
# D-052: every file Defender names is in the log with its checksum (made-up scanner output; nothing is scanned here).
$fn=[Management.Automation.Language.Parser]::ParseInput($s,[ref]$null,[ref]$null).Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-NamedFiles'},$true)
. ([scriptblock]::Create($fn.Extent.Text)); $work=Join-Path $env:TEMP ('yum-gate-'+[guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory -Path $work)
try{
    $one=Join-Path $work 'one.txt'; [IO.File]::WriteAllText($one,'abc'); $abc='ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    $named=@(Get-NamedFiles ("Scan starting...`r`nThreat                  : Name`r`nResources               : 3 total`r`n    file                : $one`r`n    containerfile       : $one`r`n    file                : $one->in\two.txt`r`n    file                : $work\gone.txt`r`n"))
    Assert-That ($named.Count -eq 3 -and $named -contains "  Defender names: one.txt  SHA-256 $abc" -and $named -contains "  Defender names: one.txt->in\two.txt  SHA-256 of the archive $abc" -and $named -contains '  Defender names: gone.txt  SHA-256 not readable') ('Named files with checksums: {0}' -f ($named -join ' | '))
    Assert-That (@(Get-NamedFiles 'Scan finished. found no threats').Count -eq 0) 'Nothing named, nothing listed.'
}finally{ Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
Assert-That (([regex]::Matches($s,'Get-NamedFiles \$v\.Text')).Count -eq 3) 'The test file, a known file and the release all list them.'
Assert-That ($s.Contains("`$state='Error'") -and $s.Contains("`$r.Code -eq 0 -and `$r.Text -match 'found no threats'")) 'Only a clear "no threats" counts as clean.'

# On anybody's own PC it refuses before it does anything: the check is its first command.
$iRefuse=$s.IndexOf("if([string]`$env:GITHUB_ACTIONS -ne 'true'){ throw "); $iFirst=$s.IndexOf('$work=Join-Path')
Assert-That ($iRefuse -gt 0 -and $iRefuse -lt $iFirst -and $iFirst -lt $s.IndexOf('Get-MpPreference')) 'The refusal comes before anything else.'
if([string]$env:GITHUB_ACTIONS -eq 'true'){   # the script itself is only ever started on GitHub's machine, here as if it were a PC
    $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'; $saved=$env:GITHUB_ACTIONS; $eap=$ErrorActionPreference
    try{
        $env:GITHUB_ACTIONS=''; $ErrorActionPreference='Continue'
        $o=& $ps -NoProfile -ExecutionPolicy Bypass -File $p -Dir (Join-Path $env:TEMP 'nothing-here') -Version 9.9.9 2>&1; $code=$LASTEXITCODE
    }finally{ $env:GITHUB_ACTIONS=$saved; $ErrorActionPreference=$eap }
    Assert-That ($code -ne 0 -and ((($o | ForEach-Object { "$_" }) -join ' ') -replace '\s+',' ') -match 'runs only on a GitHub Actions') 'It refuses to run on a PC.'
}

# The check of the gate itself never scans a pull request's own build.
$g=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\defender-gate.yml'))
Assert-That ($g -match 'Test-DefenderScan\.ps1 -Known' -and $g -notmatch '-File Tools\\Build-Release\.ps1' -and $g -notmatch 'Test-DefenderScan\.ps1 -Dir') 'The gate''s own check only looks at published versions.'
'DefenderGateTest passed: every release is scanned on both kinds of machine, a finding stops it, and the workflow only ever makes a draft.'
