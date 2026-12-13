#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.4: leftovers that are still open (an uninstaller finishing in the background) are never a Windows error box:
# YUMRAM names the program holding them, waits, and treats folders the uninstaller removed itself as done.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
. (Join-Path $repoRoot 'Core\Uninstaller.ps1')
Add-Type -AssemblyName Microsoft.VisualBasic

$box=Join-Path $env:TEMP ('yum5274-'+[guid]::NewGuid().ToString('N'))
$holder=$null
try{
    $dir=Join-Path $box 'Old Tool'; New-Item -ItemType Directory $dir -Force | Out-Null
    $file=Join-Path $dir 'engine.dll'; [IO.File]::WriteAllText($file,'x')

    # Gone already -> done, not an error.
    $r=Remove-YumPathToRecycleBin -Path (Join-Path $box 'Not There')
    Assert-That ([bool]$r.Ok -and $r.Why -match 'already gone') ("A missing folder counts as removed: {0}" -f $r.Why)

    # Another program holds a file open -> its name is given, nothing removed, no dialog.
    $holder=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile','-Command',("`$f=[IO.File]::Open('{0}','Open','Read','None'); Start-Sleep 60" -f $file))
    $t0=Get-Date; while(((Get-Date)-$t0).TotalSeconds -lt 10 -and @(Get-YumPathLockers -Path $dir).Count -eq 0){ Start-Sleep -Milliseconds 300 }
    $who=@(Get-YumPathLockers -Path $dir)
    Assert-That ($who.Count -ge 1) 'Restart Manager names the program holding the file'
    $r=Remove-YumPathToRecycleBin -Path $dir -Tries 2 -WaitSeconds 1
    Assert-That (-not [bool]$r.Ok -and $r.Why -match 'in use by' -and [IO.Directory]::Exists($dir)) ("A folder in use is kept and the reason named: {0}" -f $r.Why)

    # Once it lets go, the folder goes to the Recycle Bin.
    Stop-Process -Id $holder.Id -Force; $holder.WaitForExit(5000) | Out-Null
    $r=Remove-YumPathToRecycleBin -Path $dir
    Assert-That ([bool]$r.Ok -and -not [IO.Directory]::Exists($dir)) ("Removed once free: {0}" -f $r.Why)

    # The whole leftovers report uses the same path (no exception text for a folder that vanished).
    $script:Yum.ConfigDirectory=$box
    $done=@(Remove-YumProgramLeftovers -Program ([pscustomobject]@{Name='Test 5274';Version='';Publisher=''}) -Items @([pscustomobject]@{Type='Folder';Path=(Join-Path $box 'Vanished')}))
    Assert-That ([bool]$done[0].Removed -and $done[0].Result -match 'already gone') ("Report: {0}" -f $done[0].Result)

    Assert-That (-not (Test-YumUninstallHelperRunning) -or $true) 'Helper check runs'
    # Games managed by a launcher get "remove with YUMRAM" (Call of Duty: Steam said it was not installed).
    Assert-That ((Get-YumProgramLauncher -Program ([pscustomobject]@{UninstallString='"C:\Program Files (x86)\Steam\steam.exe" steam://uninstall/1938090';KeyName='Steam App 1938090'})) -eq 'Steam') 'Steam game detected'
    Assert-That ((Get-YumProgramLauncher -Program ([pscustomobject]@{UninstallString='"C:\ProgramData\Battle.net\Agent\Blizzard Uninstaller.exe" --lang=enUS --uid=odin';KeyName='Call of Duty'})) -eq 'Battle.net') 'Battle.net game detected'
    Assert-That ((Get-YumProgramLauncher -Program ([pscustomobject]@{UninstallString='"C:\Program Files\7-Zip\Uninstall.exe"';KeyName='7-Zip'})) -eq '') 'Normal program is not a launcher game'
    $ui=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\UninstallerPage.ps1'))
    # "Look it up": free AI answer first (no key), Wikipedia after; "Ask Google AI" opens Google's AI Mode.
    $un=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Uninstaller.ps1'))
    Assert-That ($un -match 'https://text\.pollinations\.ai/openai' -and $un -match 'FREE_LIMIT' -and $un -notmatch '(?i)api[_-]?key\s*=') 'Free keyless AI lookup, rate limit handled, no key in the code'
    Assert-That ((Get-YumProgramSearchUrl -Name 'Call of Duty' -Publisher 'Activision') -match '^https://www\.bing\.com/search\?q=') 'Search the web opens a plain Bing search (5.28.8: no Google AI Mode)'    Assert-That ($ui -match 'function Start-YumForcedRemoval' -and $ui -match 'Remove it anyway\?' -and $ui -match 'is managed by \$launcher') 'Forced removal is offered for launcher games and after "Stop waiting"'

    # Disk cleanup: an empty folder made just now is kept; an empty folder older than the cutoff goes.
    . (Join-Path $repoRoot 'Core\DiskCleanup.ps1'); Initialize-YumDiskWalkType
    $walk=Join-Path $box 'walk'; $fresh=Join-Path $walk 'just-made'; $stale=Join-Path $walk 'old-empty'
    New-Item -ItemType Directory $fresh,$stale -Force | Out-Null; (Get-Item -LiteralPath $stale).CreationTime=(Get-Date).AddDays(-3)
    [void][YumDiskWalk]::WalkEx($walk,[string[]]@('*'),24,$true,$null,$null)
    Assert-That ([IO.Directory]::Exists($fresh)) 'A folder made seconds ago is never removed by a clean'
    Assert-That (-not [IO.Directory]::Exists($stale)) 'An old empty folder is removed'
    Write-Output 'Release5274Test passed.'
}finally{
    if($null -ne $holder -and -not $holder.HasExited){ try{ Stop-Process -Id $holder.Id -Force }catch{} }
    if(Test-Path -LiteralPath $box){ Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue }
}
