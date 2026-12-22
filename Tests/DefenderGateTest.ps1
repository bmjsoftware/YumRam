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
Assert-That ($steps[$at+1] -match '^name: Attach the files to the GitHub release') 'Publishing is the very next step: nothing changes the files in between.'
Assert-That (@($steps[0..($at-1)] | Where-Object { $_ -match 'gh release (create|upload)' }).Count -eq 0) 'Nothing is published before the scan.'

$p=Join-Path $repoRoot 'Tools\Test-DefenderScan.ps1'; $s=[IO.File]::ReadAllText($p)
$errs=$null; [void][Management.Automation.Language.Parser]::ParseFile($p,[ref]$null,[ref]$errs); Assert-That (@($errs).Count -eq 0) 'The script parses.'
Assert-That ($s -match 'Remove-MpPreference -ExclusionPath' -and $s -match '-DisableArchiveScanning \$false' -and $s -match "'-SignatureUpdate'") 'Normal settings and new definitions come first.'
Assert-That ($s -match '-ExclusionExtension \$x' -and $s -match '-ExclusionProcess \$x' -and $s -match 'if\(\$maps\.Code -ne 0\)\{ throw') 'Skipped file types and programs are cleared too, and no cloud check means not checked.'
Assert-That ($s -notmatch 'Add-MpPreference' -and $s -notmatch '(?i)-Disable\w+ \$true') 'It only turns protection up: no exclusion is added and nothing is switched off.'
$iTest=$s.IndexOf('https://secure.eicar.org/'); $iScan=$s.IndexOf("@('YUMRAM.exe',`$exe)")
Assert-That ($iTest -gt 0 -and $iScan -gt $iTest) 'The test file must be found before the release is scanned.'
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
'DefenderGateTest passed: every release is scanned right before publishing, with a test file that must be found first; a finding stops it.'
