#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-084, Q-085, Q-088): the real setup over a real YUMRAM, on a GitHub Windows machine ONLY - it installs, starts and
# closes YUMRAM, so it never runs on a PC where somebody uses YUMRAM.
#   S1 YUMRAM lives in another folder and is open: setup without a folder updates THAT one, closes it first, opens it again
#   S2 a choice made in setup while YUMRAM was open is still there after the restart
#   S3 setup into a different folder leaves the open YUMRAM alone
#   S4 an update stopped half-way: the next start puts the kept version back and YUMRAM runs
#   S5 a first installation stopped half-way: YUMRAM.exe says so and starts nothing
#   S6 a YUMRAM that does not close: setup changes nothing and reports an error
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out)
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'This test runs only on GitHub''s machines.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Results=New-Object System.Collections.Generic.List[object]; $script:LogFile=Join-Path $Out 'setup-upgrade-5293.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:LogFile -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Results.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Get-Yum([string]$Dir){ @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$Dir\App\YUMRAM.ps1*" } | ForEach-Object { [int]$_.ProcessId }) }
function Stop-Yum([string]$Dir){ foreach($i in Get-Yum $Dir){ try{ Stop-Process -Id $i -Force }catch{} } }
function Get-Text([string]$File){ if([IO.File]::Exists($File)){ $s=New-Object IO.StreamReader((New-Object IO.FileStream($File,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))); try{ return $s.ReadToEnd() }finally{ $s.Dispose() } }; return '' }
function Wait-Until([scriptblock]$What,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(& $What){ return $true }; Start-Sleep -Milliseconds 500 }; return $false }
# Not Start-Process -Wait: that also waits for the YUMRAM setup opens again.
function Invoke-Setup([string[]]$With){ $p=Start-Process -FilePath $script:Setup -ArgumentList $With -PassThru; $null=$p.Handle; if(-not $p.WaitForExit(240000)){ try{ $p.Kill() }catch{}; return 'timeout' }; return [string]$p.ExitCode }
# Open = its window has been up (the log says so) and it answers the close signal.
function Start-Yum([string]$Dir){ Start-Process -FilePath (Join-Path $Dir 'YUMRAM.exe') -WorkingDirectory $Dir | Out-Null
    if(-not (Wait-Until { (Get-Yum $Dir).Count -gt 0 } 60)){ throw 'YUMRAM did not start' }
    if(-not (Wait-Until { $m=$null; if([Threading.Mutex]::TryOpenExisting('Local\YUMRAM-V5-SingleInstance',[ref]$m)){ $m.Dispose(); $true }else{ $false } } 90)){ throw 'YUMRAM did not finish starting' }; Start-Sleep 12; return @(Get-Yum $Dir)[0] }

Say ('Machine: {0}' -f [Environment]::OSVersion.VersionString)
$old=$ErrorActionPreference; $ErrorActionPreference='Continue'
$bo=@(powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir (Join-Path $Out 'build') 2>&1 | ForEach-Object { [string]$_ }); $code=$LASTEXITCODE; $ErrorActionPreference=$old
if($code){ throw ('Build failed ({0}): {1}' -f $code,(($bo | Select-Object -Last 5) -join ' | ')) }
$ver=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $script:Setup=Join-Path $Out "build\YUMRAM-Setup-$ver.exe"
$std=Join-Path $env:LOCALAPPDATA 'Programs\YUMRAM'; $own=Join-Path $Out 'My programs\YUMRAM'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
$settings='{"ElevationMode":"Never","UpdateCheckEnabled":true,"MinimumAvailableGB":7.5}'

try{
    $c=Invoke-Setup @('/S',('"/D={0}"' -f $own),'/NoLaunch'); if($c -ne '0'){ throw "first install: $c" }
    [IO.File]::WriteAllText((Join-Path $own 'config.json'),$settings)
    $pid1=Start-Yum $own; [IO.File]::WriteAllText((Join-Path $own 'VERSION'),"5.0.0`r`n")
    $c=Invoke-Setup @('/S','/NoLaunch','/NoUpdateCheck')
    $again=Wait-Until { $n=@(Get-Yum $own); $n.Count -gt 0 -and $n -notcontains $pid1 } 60
    $log=Get-Text (Join-Path $own 'YUMRAM.log'); $v=(Get-Text (Join-Path $own 'VERSION')).Trim(); $loc=[string](Get-ItemProperty $key).InstallLocation
    Result 'S1' ($c -eq '0' -and $v -eq $ver -and $loc -eq $own -and -not (Test-Path -LiteralPath $std) -and $again -and $log -match 'Asked to close by YUMRAM\.exe') ('exit {0}; version there {1}; Settings > Apps points to its folder {2}; second copy made {3}; asked to close {4}; open again as another process {5}' -f $c,$v,($loc -eq $own),(Test-Path -LiteralPath $std),($log -match 'Asked to close'),$again)
    $applied=Wait-Until { -not (Test-Path -LiteralPath (Join-Path $own 'install-choices.json')) } 60; Start-Sleep 15
    $cfg=$null; try{ $cfg=(Get-Text (Join-Path $own 'config.json')) | ConvertFrom-Json }catch{}
    Result 'S2' ($applied -and $null -ne $cfg -and $cfg.UpdateCheckEnabled -eq $false -and $cfg.MinimumAvailableGB -eq 7.5) ('choice used {0}; update check {1} (wanted False); own setting kept {2}' -f $applied,$cfg.UpdateCheckEnabled,$cfg.MinimumAvailableGB)
}catch{ Result 'S1/S2' $false $_.Exception.Message }

try{
    $before=@(Get-Yum $own); $other=Join-Path $Out 'other\YUMRAM'
    foreach($n in 1,2){ $c=Invoke-Setup @('/S',('"/D={0}"' -f $other),'/NoLaunch','/NoRegister','/NoShortcuts'); if($c -ne '0'){ throw "install $n`: $c" } }
    $after=@(Get-Yum $own); Result 'S3' ($before.Count -gt 0 -and ($after -join ',') -eq ($before -join ',')) ('open before {0}, after {1}' -f ($before -join ','),($after -join ','))
}catch{ Result 'S3' $false $_.Exception.Message }
Stop-Yum $own; Start-Sleep 3

try{
    # What a power cut leaves: the mark, a kept whole version, and program files that are not all there.
    $mark=Join-Path $own 'update-unfinished.txt'; $keep=Get-Text (Join-Path $own '.previous\Core\Config.ps1'); [IO.File]::WriteAllText((Join-Path $own '.previous\VERSION'),"$ver`r`n")
    [IO.File]::WriteAllText($mark,'x'); [IO.File]::WriteAllText((Join-Path $own 'Core\Config.ps1'),'# half a file {'); [IO.File]::WriteAllText((Join-Path $own 'VERSION'),"9.9.9`r`n")
    $id=Start-Yum $own
    $log=Get-Text (Join-Path $own 'YUMRAM.log'); $v=(Get-Text (Join-Path $own 'VERSION')).Trim()
    Result 'S4' ($v -eq $ver -and $keep -and (Get-Text (Join-Path $own 'Core\Config.ps1')) -eq $keep -and -not (Test-Path -LiteralPath $mark) -and $log -match 'the last update was interrupted') ('YUMRAM runs ({0}); version {1}; the damaged file is whole again {2}; mark gone {3}' -f $id,$v,((Get-Text (Join-Path $own 'Core\Config.ps1')) -eq $keep),(-not (Test-Path -LiteralPath $mark)))
}catch{ Result 'S4' $false $_.Exception.Message }
Stop-Yum $own; Start-Sleep 3

try{
    $other=Join-Path $Out 'other\YUMRAM'; Remove-Item -LiteralPath (Join-Path $other '.previous') -Recurse -Force -ErrorAction SilentlyContinue; [IO.File]::WriteAllText((Join-Path $other 'update-unfinished.txt'),'x')
    $p=Start-Process -FilePath (Join-Path $other 'YUMRAM.exe') -WorkingDirectory $other -PassThru
    $said=Wait-Until { $p.Refresh(); $p.MainWindowHandle -ne [IntPtr]::Zero } 40; $ran=(Get-Yum $other).Count; if(-not $p.HasExited){ $p.Kill() }
    Result 'S5' ($said -and $ran -eq 0 -and (Get-Text (Join-Path $other 'YUMRAM.log')) -match 'run YUMRAM-Setup again') ('a message was shown {0}; YUMRAM processes started {1}' -f $said,$ran)
    $c=Invoke-Setup @('/S',('"/D={0}"' -f $other),'/NoLaunch','/NoRegister','/NoShortcuts'); if($c -ne '0' -or (Test-Path -LiteralPath (Join-Path $other 'update-unfinished.txt'))){ Result 'S5b' $false "setup again: $c" }else{ Result 'S5b' $true 'running setup again repairs it' }
}catch{ Result 'S5' $false $_.Exception.Message }

try{
    # A stand-in that holds YUMRAM's lock and does not react to being asked.
    $deaf=Join-Path $Out 'deaf\YUMRAM'; New-Item -ItemType Directory -Path "$deaf\App" -Force | Out-Null; [IO.File]::WriteAllText("$deaf\VERSION",'5.0.0')
    [IO.File]::WriteAllText("$deaf\App\YUMRAM.ps1",'$m=New-Object Threading.Mutex($true,"Local\YUMRAM-V5-SingleInstance"); Start-Sleep 300')
    $s=Start-Process -FilePath powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}\App\YUMRAM.ps1"' -f $deaf)) -WindowStyle Hidden -PassThru; Start-Sleep 6
    $c=Invoke-Setup @('/S',('"/D={0}"' -f $deaf),'/NoLaunch','/NoRegister','/NoShortcuts')
    Result 'S6' ($c -eq '1' -and (Get-Text "$deaf\VERSION") -eq '5.0.0' -and -not (Test-Path -LiteralPath "$deaf\YUMRAM.exe") -and -not $s.HasExited) ('exit {0} (wanted 1); version still {1}; not ended {2}' -f $c,(Get-Text "$deaf\VERSION"),(-not $s.HasExited))
    if(-not $s.HasExited){ $s.Kill() }
}catch{ Result 'S6' $false $_.Exception.Message }

$fail=@($script:Results | Where-Object { -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}' -f $script:Results.Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
exit $fail.Count
