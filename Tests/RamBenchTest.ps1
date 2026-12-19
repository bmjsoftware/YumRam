#requires -Version 5.1
<#
The memory bench (Tools\Bench-Ram.ps1, Tools\Compare-RamVersions.ps1, .github\workflows\ram-bench.yml).

The bench trims real programs and fills memory, so it must only ever run on a GitHub runner. This test checks the
things that keep it there and keep it honest, and that its test programs build:
  - both scripts refuse to start anywhere else, and start nothing when they refuse;
  - the bench refuses while a YUMRAM is running;
  - it never reads the version's own "freed" or "gain" figures;
  - the workflow can only read the repository, and nothing typed into its form reaches a command line.
It starts none of the test programs.
#>
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
function Assert-That { param([bool]$Condition,[string]$Message) if(-not $Condition){ throw "FAIL: $Message" } }
$bench=Join-Path $root 'Tools\Bench-Ram.ps1'; $compare=Join-Path $root 'Tools\Compare-RamVersions.ps1'
foreach($file in $bench,$compare){
    $errs=$null; [void][System.Management.Automation.Language.Parser]::ParseFile($file,[ref]$null,[ref]$errs)
    Assert-That (@($errs).Count -eq 0) ("{0} reads without errors." -f (Split-Path -Leaf $file))
}
$tmp=Join-Path $env:TEMP ('yumram-rambench-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$savedActions=$env:GITHUB_ACTIONS
try{
    $env:GITHUB_ACTIONS=$null
    $ownNames='yumgame','yumidle','yumbusy','yumpress'
    $before=@(Get-Process -Name $ownNames -ErrorAction SilentlyContinue).Count
    # One run, away from a runner: refused before anything is made or started.
    $work=Join-Path $tmp 'work'
    $said=& { $ErrorActionPreference='Continue'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $bench -CodeRoot $root -BinDir (Join-Path $tmp 'bin') -WorkDir $work -OutFile (Join-Path $tmp 'run.json') 2>&1 | Out-String }
    Assert-That ($LASTEXITCODE -ne 0 -and $said -match 'GitHub Actions runner only' -and -not (Test-Path -LiteralPath $work) -and -not (Test-Path -LiteralPath (Join-Path $tmp 'run.json'))) ("Away from a runner one bench run refuses and makes nothing: {0}" -f $said)
    # Both versions side by side, away from a runner: refused as well.
    $out=Join-Path $tmp 'out'
    $said=& { $ErrorActionPreference='Continue'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compare -OldRoot $root -OutDir $out 2>&1 | Out-String }
    Assert-That ($LASTEXITCODE -ne 0 -and $said -match 'GitHub Actions runner only' -and -not (Test-Path -LiteralPath $out)) ("Away from a runner the comparison refuses and makes nothing: {0}" -f $said)
    Assert-That (@(Get-Process -Name $ownNames -ErrorAction SilentlyContinue).Count -eq $before) 'A refusal starts no test program.'
    # The test programs build (built only, never started here).
    $said=& { $ErrorActionPreference='Continue'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compare -OldRoot $root -OutDir $out -BuildOnly 2>&1 | Out-String }
    Assert-That ($LASTEXITCODE -eq 0) ("The test programs build: {0}" -f $said)
    foreach($name in $ownNames){ Assert-That (Test-Path -LiteralPath (Join-Path $out ("bin\{0}.exe" -f $name))) ("{0}.exe was built." -f $name) }
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $out 'ram-bench.json')) -and -not (Test-Path -LiteralPath (Join-Path $out 'runs'))) 'Building alone measures nothing.'
    Assert-That (@(Get-Process -Name $ownNames -ErrorAction SilentlyContinue).Count -eq $before) 'Building starts no test program.'
} finally {
    $env:GITHUB_ACTIONS=$savedActions
    try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction Stop }catch{}
}

$benchSrc=[IO.File]::ReadAllText($bench); $compareSrc=[IO.File]::ReadAllText($compare)
Assert-That ($benchSrc -match "MainWindowTitle -eq 'YUMRAM'" -and $benchSrc -match 'A YUMRAM is running on this PC') 'The bench refuses while a YUMRAM is running.'
$guardAt=$benchSrc.IndexOf('GitHub Actions runner only'); $firstStart=$benchSrc.IndexOf('New-Item -ItemType Directory')
Assert-That ($guardAt -gt 0 -and $firstStart -gt $guardAt -and $benchSrc.IndexOf("App\Bootstrap.ps1'") -gt $guardAt) 'The refusal comes before anything is made or loaded.'
Assert-That ($benchSrc -notmatch 'AvailableImprovementGB|TargetShortfallGB|WorkingSetReduced|\.FreedGB|TotalAvailableImprovement') 'The bench never reads the version''s own "freed" or "gain" figures.'
Assert-That ($benchSrc -match 'Invoke-YumBackgroundController' -and $benchSrc -notmatch 'Cli\.ps1|Start-YumWorker') 'The automatic treatment calls the controller itself, never the command line or the worker.'
Assert-That ($benchSrc -match "ProtectedProcesses'\]=@\(@\(\`$script:Yum\.Config\.ProtectedProcesses\)\+@\('yumpress'\)\)") 'Only the pressure program is kept out of cleaning; the test game is left to the version''s own protection.'
Assert-That ($benchSrc.Contains("if(`$Kind -ne 'Press' -and `$fileThem){ try{ Register-BenchProgram `$proc }") -and $benchSrc.Contains("`$fileThem=(`$Treatment -ne 'AutomaticNothingFiled')") -and $benchSrc.Contains('Set-YumManualOrganization -Item $item') -and $benchSrc.Contains('TestProgramsTheEngineMayClean')) 'The test programs are filed by hand through the version''s own function (the pressure program never), and each run says how many the engine may clean.'
Assert-That ($compareSrc -match 'StartsWith\(\$bin,\[StringComparison\]::OrdinalIgnoreCase\)') 'Leftovers are only stopped when they are the bench''s own copies.'
Assert-That ($compareSrc -notmatch '(?i)\bpass(ed)?\b\s*[:=]\s*\$true|verdict') 'The comparison gives numbers, no verdict (the gate is QA''s).'

$yml=[IO.File]::ReadAllText((Join-Path $root '.github\workflows\ram-bench.yml'))
Assert-That ($yml -match '(?ms)^permissions:\s*\r?\n\s+contents: read\s*\r?\n\s*\r?\n' -and $yml -notmatch '(?m)^\s+\w[\w-]*:\s*write\s*$') 'The workflow can only read the repository.'
Assert-That ($yml -notmatch 'pull_request|schedule:|issue_comment') 'The workflow runs only on our own bench branches or by hand.'
$runLines=@(); $inRun=$false
foreach($line in ($yml -split "\r?\n")){
    if($line -match '^\s+run:\s*(.*)$'){ $inRun=$true; $runLines+=$Matches[1]; continue }
    if($inRun -and $line -match '^\s{10,}\S'){ $runLines+=$line; continue }
    $inRun=$false
}
Assert-That ($runLines.Count -gt 0 -and @($runLines | Where-Object { $_ -match '\$\{\{' }).Count -eq 0) 'Nothing typed into the form, and no branch name, is put into a command line.'
Assert-That ($yml -match 'OLD_REF' -and $yml -match "notmatch '\^\[A-Za-z0-9\._/-\]\+\$'") 'The old version''s name is checked before it is used.'
'RamBenchTest passed.'
