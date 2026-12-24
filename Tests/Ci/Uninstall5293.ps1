#requires -Version 5.1
# QA 2026-12-22 (D-026, round one on the finished code and round two on the draft's exact files): the REAL uninstall of
# an installed YUMRAM, run the way Windows' Apps list runs it in quiet mode (the registered QuietUninstallString,
# "YUMRAM.exe --uninstall /S"). GitHub's Windows machine ONLY: it installs, starts and removes a real YUMRAM.
# Cases:
#   U1 plain install, YUMRAM running: the uninstall closes it and removes program, settings, shortcuts, Apps entry and
#      the guard's decoy file; a file of the user's own in the install folder is kept (YUMRAM deletes only its own files).
#   U2 "Start without asking" on and YUMRAM's ad and tracker block in the hosts file: also the scheduled task, the
#      admin-only copy and the hosts block go; every other hosts line stays as it was.
# What YUMRAM says it does (Launcher\YumramLauncher.cs Uninstall): "Remove YUMRAM and its settings from this PC?", so
# config.json and stats.json going away is the expected result, not a loss.
# -Files <folder>: the draft's YUMRAM-<v>.zip, YUMRAM-Setup-<v>.exe and SHA256SUMS.txt, checked and used instead of a build.
param([Parameter(Mandatory=$true)][string]$Repo,[Parameter(Mandatory=$true)][string]$Out,[string]$Files='')
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
$Repo=(Resolve-Path -LiteralPath $Repo).Path
if(Test-Path -LiteralPath $Out){ Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Path $Out | Out-Null
$script:Results=New-Object System.Collections.Generic.List[object]
$script:LogFile=Join-Path $Out 'uninstall-5293.txt'
function Say([string]$t){ $l=('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'),$t); Write-Host $l; Add-Content -LiteralPath $script:LogFile -Value $l }
function Result([string]$Id,[bool]$Pass,[string]$Detail){ $script:Results.Add([pscustomobject]@{Id=$Id;Pass=$Pass;Detail=$Detail}); Say ('{0} {1}: {2}' -f $(if($Pass){'PASS'}else{'FAIL'}),$Id,$Detail) }
function Invoke-Native([scriptblock]$Call){ $e=$ErrorActionPreference; $ErrorActionPreference='Continue'; try{ return @(& $Call 2>&1 | ForEach-Object { [string]$_ }) }finally{ $ErrorActionPreference=$e } }
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Say ('Machine: {0}; image: {1}; elevated: {2}' -f [Environment]::OSVersion.VersionString,[string]$env:ImageOS,$admin)

# ---------------------------------------------------------------- the candidate
$v=([IO.File]::ReadAllText((Join-Path $Repo 'VERSION'))).Trim(); $cd=Join-Path $Out 'cand'; New-Item -ItemType Directory -Path $cd | Out-Null
if($Files){
    $fd=(Resolve-Path -LiteralPath $Files).Path; $sums=@(Get-Content -LiteralPath (Join-Path $fd 'SHA256SUMS.txt') | ForEach-Object { $_.Trim() })
    foreach($n in @("YUMRAM-$v.zip","YUMRAM-Setup-$v.exe")){ Copy-Item -LiteralPath (Join-Path $fd $n) -Destination (Join-Path $cd $n) -Force; $h=(Get-FileHash -LiteralPath (Join-Path $cd $n) -Algorithm SHA256).Hash.ToLowerInvariant(); if($sums -notcontains "$h  $n"){ throw ('Candidate (given): {0} ({1}) is not the file in its SHA256SUMS.txt' -f $n,$h) }; Say ('Candidate (given) {0}: {1}, matches its SHA256SUMS.txt' -f $n,$h) }
} else {
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'Tools\Build-Release.ps1') -OutDir $cd }
    if($LASTEXITCODE){ throw ('Build failed: {0}' -f (($o | Select-Object -Last 5) -join ' | ')) }
    Say ('Candidate built here: setup {0}' -f (Get-FileHash -LiteralPath (Join-Path $cd "YUMRAM-Setup-$v.exe")).Hash.ToLowerInvariant())
}
$setup=Join-Path $cd "YUMRAM-Setup-$v.exe"

# ---------------------------------------------------------------- helpers
$appsKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\YUMRAM'
$lnks=@((Join-Path ([Environment]::GetFolderPath('Programs')) 'YUMRAM.lnk'),(Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'YUMRAM.lnk'))
$decoy=Join-Path ([Environment]::GetFolderPath('MyDocuments')) '!YUMRAM guard - do not open.docx'
$hostsPath=Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$uLog=Join-Path $env:TEMP 'YUMRAM-uninstall.log'
function Install-Candidate([string]$Dir){
    Say ('installing {0} into {1} (setup /S, 3 minutes at most)' -f $v,$Dir)
    $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$Dir",'/NoLaunch') -PassThru
    if(-not $p.WaitForExit(180000)){ try{ Stop-Process -Id $p.Id -Force }catch{}; throw 'the installer did not finish in 3 minutes' }
    if($p.ExitCode){ throw ('setup exit {0}' -f $p.ExitCode) }
    if(-not (Test-Path (Join-Path $Dir 'YUMRAM.exe'))){ throw 'setup left no YUMRAM.exe' }
    [IO.File]::WriteAllText((Join-Path $Dir 'config.json'),'{"Marker":"keep-me-5293","ElevationMode":"Never","UpdateCheckEnabled":false}')
    [IO.File]::WriteAllText((Join-Path $Dir 'stats.json'),'{"Day":"2026-12-20","TodayGB":1.5,"TodayRuns":2,"TotalGB":42.5,"TotalRuns":30,"BestGB":3.25,"Since":"2026-11-01"}')   # as YUMRAM saves it
    [IO.File]::WriteAllText((Join-Path $Dir 'my-own-notes.txt'),'a file the user put here')
}
function Get-YumProcs([string]$Dir){ return @(Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*" }) }
function Get-Before([string]$Dir){
    $q=''; try{ $q=[string](Get-ItemProperty $appsKey).QuietUninstallString }catch{}
    return [pscustomobject]@{Quiet=$q;Lnks=@($lnks | Where-Object { Test-Path -LiteralPath $_ });Apps=(Test-Path $appsKey)}
}
function Invoke-QuietUninstall([string]$Quiet){
    if($Quiet -notmatch '^"([^"]+)"\s*(.*)$'){ throw ('QuietUninstallString not understood: {0}' -f $Quiet) }
    $exe=$Matches[1]; $args1=$Matches[2]
    Say ('running the registered quiet uninstall: "{0}" {1}' -f $exe,$args1)
    $p=Start-Process -FilePath $exe -ArgumentList $args1 -PassThru
    if(-not $p.WaitForExit(240000)){ try{ Stop-Process -Id $p.Id -Force }catch{}; return 'none (not finished in 4 minutes)' }
    return [string]$p.ExitCode
}
function Wait-Gone([string]$Path,[int]$Seconds=30){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $Seconds){ if(-not (Test-Path -LiteralPath $Path)){ return $true }; Start-Sleep 1 }; return $false }
function Get-Left([string]$Dir){ if(-not (Test-Path -LiteralPath $Dir)){ return @() }; return @(Get-ChildItem -LiteralPath $Dir -Force | ForEach-Object Name) }
function Get-ULog([datetime]$Since){ if(-not (Test-Path $uLog)){ return @() }; return @(Get-Content -LiteralPath $uLog | Where-Object { $_ -match '^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\]' -and [datetime]$Matches[1] -ge $Since.AddSeconds(-1) }) }

# ---------------------------------------------------------------- U1: plain, YUMRAM running
try{
    $dir=Join-Path $Out 'i-U1'; Install-Candidate $dir
    [IO.File]::WriteAllText($decoy,'qa decoy stand-in'); (Get-Item -LiteralPath $decoy).Attributes='Hidden'
    $b=Get-Before $dir
    Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null
    $run=$false; $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 60 -and -not $run){ $run=[bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$dir*YUMRAM.ps1*" }); Start-Sleep 1 }
    Say ('U1: YUMRAM running before the uninstall {0}; Apps entry {1}; shortcuts {2}; quiet uninstall "{3}"' -f $run,$b.Apps,($b.Lnks.Count),$b.Quiet)
    Start-Sleep 15
    $t0=Get-Date; $code=Invoke-QuietUninstall $b.Quiet
    $exeGone=Wait-Gone (Join-Path $dir 'YUMRAM.exe') 30; Start-Sleep 3
    $left=Get-Left $dir; $procs=Get-YumProcs $dir
    $own=@($left | Where-Object { $_ -ne 'my-own-notes.txt' -and $_ -ne 'LICENSE' })   # the licence text could be another program's: with somebody else's files there it stays
    $settingsGone=-not (Test-Path (Join-Path $dir 'config.json')) -and -not (Test-Path (Join-Path $dir 'stats.json'))
    $notesKept=Test-Path (Join-Path $dir 'my-own-notes.txt')
    $lnkLeft=@($lnks | Where-Object { Test-Path -LiteralPath $_ }); $appsLeft=Test-Path $appsKey; $decoyLeft=Test-Path -LiteralPath $decoy
    $log=Get-ULog $t0
    Result 'U1' ($run -and $code -eq '0' -and $exeGone -and $own.Count -eq 0 -and $settingsGone -and $notesKept -and $lnkLeft.Count -eq 0 -and -not $appsLeft -and -not $decoyLeft -and $procs.Count -eq 0 -and $b.Quiet -match '--uninstall /S$') ('quiet uninstall exit {0}; YUMRAM was running {1} and is closed {2}; YUMRAM.exe gone {3}; YUMRAM files left {4} ({5}); settings (config.json, stats.json) gone {6}; the user''s own file kept {7}; shortcuts before {8}, left {9}; Apps entry left {10}; decoy left {11}; uninstall log: {12}' -f $code,$run,($procs.Count -eq 0),$exeGone,$own.Count,($own -join ','),$settingsGone,$notesKept,$b.Lnks.Count,($lnkLeft -join ','),$appsLeft,$decoyLeft,(($log | Select-Object -Last 4) -join ' / '))
}catch{ Result 'U1' $false $_.Exception.Message }finally{ if(Test-Path -LiteralPath $decoy){ Remove-Item -LiteralPath $decoy -Force } }

# ---------------------------------------------------------------- U2: "Start without asking" + hosts block
$hostsBefore=$null
try{
    if(-not $admin){ throw 'SKIPPED: the machine is not elevated' }
    $dir=Join-Path $Out 'i-U2'; Install-Candidate $dir
    $drv=Join-Path $Out 'noprompt-driver.ps1'
    @'
param([string]$Installed)
$ErrorActionPreference='Stop'
try{ . (Join-Path $Installed 'App\Bootstrap.ps1'); Initialize-YumConfig; $r=Set-YumElevationChoice -Mode NoPrompt -StartWithWindows $false; Write-Output ('RESULT={0}|{1}|{2}' -f $r.Success,(Get-YumProtectedRoot),$r.Message) }catch{ Write-Output ('RESULT=False||'+$_.Exception.Message) }
'@ | Set-Content -LiteralPath $drv -Encoding UTF8
    $o=Invoke-Native { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $drv -Installed $dir }
    $line=@($o | Where-Object { $_ -like 'RESULT=*' } | Select-Object -Last 1); if(-not $line){ throw ('NoPrompt setup gave no result: {0}' -f (($o | Select-Object -Last 3) -join ' | ')) }
    $x=$line[0].Substring(7) -split '\|',3; if($x[0] -ne 'True'){ throw ('NoPrompt setup failed: {0}' -f $x[2]) }; $prot=$x[1]
    $taskBefore=[bool](Get-ScheduledTask -TaskName YUMRAM -TaskPath '\' -ErrorAction SilentlyContinue); $protBefore=Test-Path -LiteralPath $prot
    # YUMRAM's block, as Core\Dns.ps1 writes it (markers from Launcher\YumramLauncher.cs), after the machine's own lines
    $hostsBefore=[IO.File]::ReadAllBytes($hostsPath)
    $e=[Text.Encoding]::GetEncoding(28591); $orig=$e.GetString($hostsBefore)
    $sep=$(if($orig.Length -and -not $orig.EndsWith("`n")){ "`r`n" }else{ '' })
    [IO.File]::WriteAllBytes($hostsPath,$e.GetBytes($orig+$sep+"# >>> YUMRAM ad and tracker blocking - start`r`n0.0.0.0 qa-test-ads.invalid`r`n0.0.0.0 qa-test-tracker.invalid`r`n# <<< YUMRAM ad and tracker blocking - end`r`n"))
    $b=Get-Before $dir
    Say ('U2: task {0}; admin-only copy {1} ({2}); hosts block written; quiet uninstall "{3}"' -f $taskBefore,$protBefore,$prot,$b.Quiet)
    $t0=Get-Date; $code=Invoke-QuietUninstall $b.Quiet
    $exeGone=Wait-Gone (Join-Path $dir 'YUMRAM.exe') 30; Start-Sleep 3
    $left=@(Get-Left $dir | Where-Object { $_ -ne 'my-own-notes.txt' -and $_ -ne 'LICENSE' })
    $taskLeft=[bool](Get-ScheduledTask -TaskName YUMRAM -TaskPath '\' -ErrorAction SilentlyContinue); $protLeft=Test-Path -LiteralPath $prot
    $after=$e.GetString([IO.File]::ReadAllBytes($hostsPath)); $blockLeft=$after.Contains('YUMRAM ad and tracker blocking')
    $othersSame=($after.TrimEnd("`r","`n") -eq $orig.TrimEnd("`r","`n"))
    $log=Get-ULog $t0
    Result 'U2' ($taskBefore -and $protBefore -and $code -eq '0' -and $exeGone -and $left.Count -eq 0 -and -not $taskLeft -and -not $protLeft -and -not $blockLeft -and $othersSame -and -not (Test-Path $appsKey)) ('quiet uninstall exit {0}; YUMRAM.exe gone {1}; YUMRAM files left {2} ({3}); task before {4}, left {5}; admin-only copy before {6}, left {7}; hosts block left {8}; the other hosts lines unchanged {9}; Apps entry left {10}; uninstall log: {11}' -f $code,$exeGone,$left.Count,($left -join ','),$taskBefore,$taskLeft,$protBefore,$protLeft,$blockLeft,$othersSame,(Test-Path $appsKey),(($log | Select-Object -Last 6) -join ' / '))
}catch{ Result 'U2' $false $_.Exception.Message }finally{
    if($null -ne $hostsBefore){ try{ [IO.File]::WriteAllBytes($hostsPath,$hostsBefore) }catch{ Say ('could not put the hosts file back: {0}' -f $_.Exception.Message) } }
    try{ Unregister-ScheduledTask -TaskName YUMRAM -TaskPath '\' -Confirm:$false -ErrorAction SilentlyContinue }catch{}
}

# ---------------------------------------------------------------- summary
if(Test-Path $uLog){ Copy-Item -LiteralPath $uLog -Destination (Join-Path $Out 'YUMRAM-uninstall.log') -Force }
$fail=@($script:Results | Where-Object { -not $_.Pass })
Say ('SUMMARY: {0} checks, {1} failed: {2}' -f $script:Results.Count,$fail.Count,(($fail | ForEach-Object Id) -join ', '))
$script:Results | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Out 'uninstall-5293.json') -Encoding UTF8
if($env:GITHUB_STEP_SUMMARY){ Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding UTF8 -Value (@('### Uninstall (5.29.3)','','```')+@(Get-Content -LiteralPath $script:LogFile)+@('```')) }
exit $fail.Count
