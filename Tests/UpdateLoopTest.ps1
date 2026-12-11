#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.5: from a OneDrive (or other linked) folder the updater refused every install, and the failure count lived in
# memory only - YUMRAM downloaded, tried, failed and restarted every ~15 minutes. Now it says why once and stops,
# and a version that failed to install twice is not tried again (counted across restarts).
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$t=Join-Path $env:TEMP ('yum-updloop-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory "$t\real\YUMRAM" -Force | Out-Null
$old=$script:Yum.ConfigDirectory
try{
    cmd /c mklink /J "$t\link" "$t\real" | Out-Null
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root "$t\real\YUMRAM") -eq '') 'A plain folder can update itself.'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root "$t\link\YUMRAM") -match 'OneDrive or linked') 'A folder inside a link (OneDrive) is not tried.'
    $script:Yum.ConfigDirectory=$t
    Add-YumUpdateAttempt -Version '9.9.9'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root "$t\real\YUMRAM") -eq '') 'One failed install is tried again.'
    Add-YumUpdateAttempt -Version '9.9.9'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.9' -Root "$t\real\YUMRAM") -match 'did not work twice') 'Two failed installs of the same version stop it.'
    Assert-That ((Get-YumUpdateInstallBlock -Version '9.9.10' -Root "$t\real\YUMRAM") -eq '') 'A newer version gets a fresh try.'
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
    Assert-That ($mw -match 'Get-YumUpdateInstallBlock -Version' -and $mw -match 'Add-YumUpdateAttempt -Version') 'The automatic update checks the block and counts each install.'
}finally{
    $script:Yum.ConfigDirectory=$old
    try{ cmd /c rmdir "$t\link" 2>$null }catch{}
    Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host 'UpdateLoopTest passed.'
