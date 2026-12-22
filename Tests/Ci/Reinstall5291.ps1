#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# Issue 124: does the published 5.29.1 installer bring YUMRAM back when 5.29.2's YUMRAM.exe is gone?
# Runs only on a GitHub Actions machine. -Old and -New are the two published installers, which the workflow gets with
# "gh release download" and compares with each release's SHA256SUMS.txt.
#   A  YUMRAM is closed    -> 5.29.1 setup window, Finish -> YUMRAM opens
#   B  YUMRAM still runs   -> 5.29.1 setup window, Finish -> what the person sees; then YUMRAM is closed and opened again
param([Parameter(Mandatory=$true)][ValidateSet('A','B')][string]$Case,[Parameter(Mandatory=$true)][string]$Old,
      [Parameter(Mandatory=$true)][string]$New,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
$oldVersion=[IO.Path]::GetFileNameWithoutExtension($Old) -replace '^YUMRAM-Setup-',''
$newVersion=[IO.Path]::GetFileNameWithoutExtension($New) -replace '^YUMRAM-Setup-',''
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
. (Join-Path $PSScriptRoot 'SetupWindowFirstStart.ps1') -Setup $New -Setup288 $Old -Out $Out -HelpersOnly

$dir=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'
$exe=Join-Path $dir 'YUMRAM.exe'; $log=Join-Path $dir 'YUMRAM.log'; $config=Join-Path $dir 'config.json'
$startLink=Join-Path ([Environment]::GetFolderPath('Programs')) 'YUMRAM.lnk'
$deskLink=Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'YUMRAM.lnk'

function Get-LogLength{ if(Test-Path -LiteralPath $log){ return [long]([IO.File]::ReadAllText($log)).Length }; return [long]0 }
function Get-MainProcess{
    $p=Get-YumProcs $dir | Where-Object { [string]$_.CommandLine -like '*YUMRAM.ps1*' } | Select-Object -First 1
    if($p){ return [string]$p.ProcessId }; return ''
}
function Get-Settings{
    $h=@{}; $j=[IO.File]::ReadAllText($config) | ConvertFrom-Json
    foreach($p in $j.PSObject.Properties){ $h[$p.Name]=ConvertTo-Json -InputObject $p.Value -Compress -Depth 6 }
    return $h
}
function Test-Link([string]$Link){
    if(-not (Test-Path -LiteralPath $Link)){ return $false }
    $shell=New-Object -ComObject WScript.Shell
    return ([string]$shell.CreateShortcut($Link).TargetPath -eq $exe)
}

try{
    # ---- 5.29.2 as a person has it: installed with its window, opened, two settings changed, opened again
    $rc=Invoke-SetupWindow $Old $dir 'old'
    $o=Wait-YumOpen $dir 0 'old' 150
    Check ($rc -eq 0 -and $o.Opened -and (Get-Ver $dir) -eq $oldVersion) "$oldVersion is installed and opens" "exit $rc, VERSION $(Get-Ver $dir), error '$($o.Error)'"
    Stop-Yum $dir
    $j=[IO.File]::ReadAllText($config) | ConvertFrom-Json
    $j.MemoryGoalAuto=$false; $j.MinimumAvailableGB=3.5; $j.UpdateAutoInstall=$false   # a goal of your own is not automatic
    [IO.File]::WriteAllText($config,(ConvertTo-Json -InputObject $j -Depth 8))
    $from=Get-LogLength
    Start-Process -FilePath $exe -WorkingDirectory $dir
    $o=Wait-YumOpen $dir $from 'old-again' 150
    $s=Get-Settings
    Check ($o.Opened -and $s.MinimumAvailableGB -eq '3.5' -and $s.UpdateAutoInstall -eq 'false') "$oldVersion opens again with the changed settings" "goal $($s.MinimumAvailableGB), install updates $($s.UpdateAutoInstall)"

    # ---- what is left after the program file was removed
    if($Case -eq 'A'){ Stop-Yum $dir }
    $before=Get-Settings; $oldProcess=Get-MainProcess; $from=Get-LogLength
    Remove-Item -LiteralPath $exe
    foreach($l in $startLink,$deskLink){ if(Test-Path -LiteralPath $l){ Remove-Item -LiteralPath $l } }
    Say 'YUMRAM.exe and both shortcuts are deleted'
    if($Case -eq 'B'){ Check ($oldProcess -ne '' -and (Get-MainProcess) -eq $oldProcess) "B $oldVersion still runs without its YUMRAM.exe" "process $oldProcess" }

    # ---- the 5.29.1 installer
    $rc=Invoke-SetupWindow $New $dir $Case
    Check ($rc -eq 0) "$Case the $newVersion setup window finishes" "exit $rc"
    if($Case -eq 'A'){
        $o=Wait-YumOpen $dir $from 'A' 150
        Check $o.Opened 'A YUMRAM opens after Finish' "error '$($o.Error)' | windows: $($o.Tops)"
    }else{
        Start-Sleep -Seconds 25
        $now=Get-MainProcess; $text=Get-LogTail $log $from
        if($now -eq $oldProcess){ Say "INFO B after Finish the old $oldVersion is still the one running" }else{ Say "INFO B after Finish another YUMRAM runs (process $now, before $oldProcess)" }
        Say "INFO B the log says YUMRAM was already running: $($text -match 'already running'); windows: $(@([CiW]::VisibleTops()) -join ' ; ')"
        Check ($text -notmatch '(STARTUP|BOOTSTRAP) ERROR') 'B no start-up error while the old one is open'
        Save-Screen 'B-after-finish.png'
        Stop-Yum $dir
        $from=Get-LogLength
        Start-Process -FilePath $startLink
        $o=Wait-YumOpen $dir $from 'B-again' 150
        Check $o.Opened 'B closed and opened from the Start menu, YUMRAM opens' "error '$($o.Error)' | windows: $($o.Tops)"
    }

    # ---- what the person has now
    Check ((Get-Ver $dir) -eq $newVersion -and (Test-Path -LiteralPath $exe)) "$Case $newVersion is installed and YUMRAM.exe is back" "VERSION $(Get-Ver $dir)"
    Check ((Test-Link $startLink) -and (Test-Link $deskLink)) "$Case the Start menu and desktop shortcuts are back"
    $app=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM' -ErrorAction SilentlyContinue
    Check ($app -and $app.DisplayVersion -eq $newVersion -and ([string]$app.UninstallString).Contains($exe)) "$Case the entry in Settings > Apps is right" "version $($app.DisplayVersion)"
    $s=Get-Settings; $other=@($before.Keys | Where-Object { $s[$_] -ne $before[$_] } | Sort-Object)
    Check ($s.MinimumAvailableGB -eq '3.5' -and $s.UpdateAutoInstall -eq 'false') "$Case the changed settings are kept" "settings that differ from before: $($other -join ', ')"
    Stop-Yum $dir
}catch{ $fails++; Say "FAIL stopped: $($_.Exception.Message)"; Save-Screen 'stopped.png' }
Say "RESULT case ${Case}: $fails FAIL"
[IO.File]::WriteAllLines((Join-Path $Out 'result.txt'),$lines)
if($fails){ exit 1 }
exit 0
