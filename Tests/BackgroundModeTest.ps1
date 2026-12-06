#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.8 (user: "program is laggy when running scans updating or cleaning"): every background job of the pages runs in
# Windows' background mode (low CPU, disk and memory priority), except the benchmarks, whose scores must stay true.
$ErrorActionPreference='Stop'
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$a=[YumRamBackground]::Enter(); $b=[YumRamBackground]::Leave()
Assert-That ($a -and $b) 'Background mode can be entered and left on this thread.'
$ps=[powershell]::Create(); [void]$ps.AddScript({ param($x) [YumRamBackground]::Enter() }).AddArgument(1)
try{ Assert-That ([bool](@($ps.Invoke())[0])) 'A background runspace can enter background mode.' } finally { $ps.Dispose() }
$total=0
foreach($f in 'UI\SecurityPage.ps1','UI\DiskCleanupPage.ps1','UI\UpdatesPage.ps1','UI\UninstallerPage.ps1','UI\HealthPage.ps1','UI\StartupPage.ps1','UI\WindowsBloatPage.ps1','Core\Updates.ps1'){
    $t=[IO.File]::ReadAllText((Join-Path $repoRoot $f))
    foreach($m in [regex]::Matches($t,'\$ps\.AddScript\(\{\s*param\([^)]*\)([^\r\n]*)')){
        $rest=$m.Groups[1].Value
        if($rest -match 'Benchmark\.ps1'){ Assert-That ($rest -notmatch 'YumRamBackground') ("{0}: a benchmark job must run at normal priority." -f $f); continue }
        Assert-That ($rest.TrimStart().StartsWith('try{ [void][YumRamBackground]::Enter() }catch{};')) ("{0}: a background job does not enter background mode: {1}" -f $f,$m.Value.Substring(0,[math]::Min(120,$m.Value.Length)))
        $total++
    }
}
Assert-That ($total -ge 20) ("Background jobs found: {0}" -f $total)
Write-Host ("BackgroundModeTest passed ({0} background jobs run at low priority)." -f $total)
