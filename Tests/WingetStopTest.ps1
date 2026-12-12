#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5: a program update could hang forever - Start-Process -Wait also waited for every program the installer
# started (an app it reopened). Now only winget itself is waited for, with a time limit and a Stop button.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$d=Join-Path $env:TEMP ('yum-wgstop-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $d | Out-Null
try{
    # A stand-in for winget that never finishes by itself.
    $fake=Join-Path $d 'winget.cmd'; [IO.File]::WriteAllText($fake,"@ping -n 20 127.0.0.1 >nul`r`n")
    $stop=[hashtable]::Synchronized(@{Stop=$true})
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $r=Invoke-YumWingetUpgrade -Winget $fake -Id 'Test.Program' -Stop $stop
    $sw.Stop()
    Assert-That ($sw.Elapsed.TotalSeconds -lt 10) ('Stop ends a hanging update within seconds (took {0:N0} s).' -f $sw.Elapsed.TotalSeconds)
    Assert-That (-not $r.Ok -and [string]$r.Hex -eq 'STOPPED' -and [string]$r.Text -match 'half-updated') 'A stopped update says so, in plain words.'
    $t=Get-YumWingetStopResult -Why 'timeout' -Minutes 30
    Assert-That ([string]$t.Text -match 'No answer after 30 minutes' -and -not $t.TryAdmin) 'The time limit says what happened and does not ask for administrator.'
    $du=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\DeviceUpdates.ps1')); $sa=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Admin\SystemAdmin.ps1'))
    Assert-That (-not ($du -match 'Start-Process -FilePath \$Winget[^\r\n]*-Wait') -and -not ($sa -match 'Start-Process -FilePath \$w [^\r\n]*-Wait') -and $sa -match 'WaitForExit\(30\*60\*1000\)') 'Neither winget run waits for the programs an installer starts.'
    $up=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UpdatesPage.ps1')); $ux=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Updates.xaml'))
    # 5.28.7 (user: "update all - nothing"): every page finds winget the same way - also as administrator, where PATH
    # is cut to Windows' folders - and an update that cannot start says so (notice + log), not only in small print.
    $ui=(@('UI\UpdatesPage.ps1','UI\HealthPage.ps1','UI\SecurityPage.ps1') | ForEach-Object { [IO.File]::ReadAllText((Join-Path $repoRoot $_)) }) -join "`n"
    Assert-That ($ui -notmatch 'Get-Command winget') 'No page looks for winget on PATH alone.'
    Assert-That ($up -match '\$w=Get-YumWingetPath' -and $up -match 'function Show-YumUpdatesFailure' -and $up -match 'Show-YumToast -Text \$m -Kind Warn -Seconds 7' -and ([regex]::Matches($up,'catch\{ Show-YumUpdatesFailure -State')).Count -ge 3) 'Updates start with Get-YumWingetPath and failures are shown and logged.'
    $sec=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Security.ps1'))
    Assert-That ($sec -match 'if\(\$admin\)\{ return \(Get-YumSignedWingetPath\) \}' -and $sec -match "Get-AuthenticodeSignature -LiteralPath \`$w") 'As administrator winget comes only from the signed App Installer package.'
    $wp=Get-YumWingetPath; if($wp){ Assert-That ([IO.File]::Exists($wp)) 'The winget path found exists.' }
    Assert-That ($ux -match 'x:Name="ActStop"' -and $up -match "-Stop \`$P[ }]" -and $up -match "\`$p\['Stop'\]=\`$true") 'The Updates page has a Stop button that reaches the running update.'
}finally{
    Get-CimInstance Win32_Process -Filter "Name='PING.EXE'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match '-n 20 127\.0\.0\.1' } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} }
    Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'WingetStopTest passed.'
