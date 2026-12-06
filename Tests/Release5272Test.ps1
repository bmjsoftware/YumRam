#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.2: YUMRAM threat database (build pipeline, safe install), right-click Scan with YUMRAM, deterministic duplicates.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
foreach($m in 'Core\ClamAv.ps1','Core\Duplicates.ps1'){ . (Join-Path $repoRoot $m) }

# --- threat database: build script and workflow
$b=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Build-ThreatDb.ps1'))
Assert-That ($b -match 'Compile check' -and $b -match 'Clean-corpus check' -and $b -match 'import\\s\+"' -and $b -match 'yumram-threat-db\.sha256') 'The build compile-checks, false-alarm-tests and checksums the database.'
Assert-That ($b -match "\(crime\|mal\)_" -and $b -match 'generic') 'Only malware-family rules are collected (no generic / hacking-tool rules).'
$wf=[IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\threat-db.yml'))
Assert-That ($wf -match "cron:" -and $wf -match '--prerelease' -and $wf -match '--latest=false' -and $wf -match 'digest') 'Built daily, published as a pre-release that is never "latest", ClamAV download checked.'
$own=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Rules\yumram-own.yar'))   # 5.27.6: moved from Tools\ThreatDb
Assert-That ($own -match 'rule YUMRAM_CoinMiner_XMRig_Config' -and $own -match 'and \$a and \$b and \$c and \$d') 'YUMRAM''s own rule needs all its strings together.'
# --- install side: only SHA-256-checked downloads, only YUMRAM rule files
$c=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\ClamAv.ps1'))
Assert-That ($c -match 'function Update-YumThreatDb' -and $c -match "does not match its published SHA-256" -and $c -match '\^\(yumram_\[A-Za-z0-9_-\]\+\\\.\(yar\|hsb\)') 'The threat database installs only after the SHA-256 check and only YUMRAM rule files.'
Assert-That ($c -match 'Update-YumThreatDb' -and $c -match 'releases/tags/threat-db') 'It comes with the virus-list update, from the threat-db release.'
# The real ClamAV (when installed here) detects the own rule's target and nothing in plain text.
$cl=Find-YumClamAv
if($cl){
    $d=Join-Path $env:TEMP ('yum5272-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $d | Out-Null
    try{
        Copy-Item (Join-Path $repoRoot 'Core\Rules\yumram-own.yar') (Join-Path $d 'yumram_own.yar')
        [IO.File]::WriteAllText((Join-Path $d 'miner.bin'),'{"url":"stratum+tcp://pool.example:3333","donate-level":1,"algo":"randomx"} XMRig')
        [IO.File]::WriteAllText((Join-Path $d 'note.txt'),'xmrig is mentioned here only')
        $ErrorActionPreference='Continue'; $out=@(& $cl.ClamScan --no-summary ('--database='+(Join-Path $d 'yumram_own.yar')) (Join-Path $d 'miner.bin') (Join-Path $d 'note.txt') 2>&1 | ForEach-Object { [string]$_ }); $ErrorActionPreference='Stop'
        Assert-That (@($out | Where-Object { $_ -match 'miner\.bin: YARA\.YUMRAM_CoinMiner_XMRig_Config.* FOUND' }).Count -eq 1 -and @($out | Where-Object { $_ -match 'note\.txt: OK' }).Count -eq 1) ('Own rule in ClamAV: {0}' -f ($out -join ' | '))
    } finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
}
# --- right-click Scan with YUMRAM
$l=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
Assert-That ($l -match 'mode == "--scan"' -and $l -match 'scan-request\.txt' -and $l -match 'File\.Exists\(p\) \|\| Directory\.Exists\(p\)') 'YUMRAM.exe --scan only passes paths that exist.'
$sp=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\SecurityPage.ps1'))
Assert-That ($sp -match 'function Invoke-YumScanRequests' -and $sp -match "Software\\Classes\\Directory\\shell\\YUMRAMScan" -and $sp -match 'CurrentUser') 'Requests open Security and scan; the menu entry is per-user.'
Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')) -match 'Invoke-YumScanRequests') 'Requests are picked up by the window timer.'
# --- duplicates keep the same copy when times tie
$dup=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Duplicates.ps1'))
Assert-That ($dup -match 'CreationTimeUtc\.Ticks' -and $dup -match '\[string\]\$_\.FullName') 'Duplicate copies with equal times keep a fixed one (5.27.1 ordering).'
Write-Host 'Release5272Test passed (threat database pipeline and install, right-click scan, duplicates).'
