#requires -Version 5.1
# YUMRAM QA (27 Dec 2026, CEO go of 27 Dec for line 111): does GitHub's Windows 11 machine get lost when YUMRAM runs
# with administrator rights and real-time protection on? Run 52003368099 lost its machine once, in one long step.
# Here the same work is cut into short steps; every minute is its own step and sends one line out, so a lost machine
# tells where it was. -Mode without: the same minutes with no YUMRAM file on the machine at all.
# GitHub's machines only. Nothing is stored; no file goes anywhere; samples are never sent (read back in the workflow).
param([ValidateSet('with','without')][string]$Mode='with',[ValidateSet('build','install','start','mark','minute','end')][string]$Stage='minute',[int]$N=0,[string]$Label='',[string]$App='')
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'GitHub machines only: this never runs on a person''s PC.' }
$W=Join-Path $env:RUNNER_TEMP 'aw'; if(-not (Test-Path -LiteralPath $W)){ New-Item -ItemType Directory -Path $W | Out-Null }
$Dir=Join-Path $W 'i'; $Bld=Join-Path $W 'b'; $T0File=Join-Path $W 't0.txt'; $FirstFile=Join-Path $W 'first.txt'
function Note([string]$t){ $t=($t -replace [regex]::Escape($W),'<work>') -replace "[\r\n]+",' '; Write-Host ('::notice title=QA 111 {0} {1} {2}{3}::{4}' -f $Mode,$Label,$Stage,$(if($N){" $N"}else{''}),$t) }
function Yum-Count{ return @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$Dir*YUMRAM.ps1*" }).Count }
function Facts{
    $os=Get-CimInstance Win32_OperatingSystem; $cpu=(Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average
    $rt='?'; $defs='?'; try{ $s=Get-MpComputerStatus -ErrorAction Stop; $rt=$s.RealTimeProtectionEnabled; $defs=$s.AntivirusSignatureVersion }catch{ $rt='no answer' }
    $t0=Get-Date; try{ $t0=[datetime]::Parse([IO.File]::ReadAllText($FirstFile)) }catch{}
    $det=@(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $t0.AddSeconds(-2) }).Count
    $mp=Get-Process -Name MsMpEng -ErrorAction SilentlyContinue | Select-Object -First 1
    $top=@(Get-Process | Sort-Object CPU -Descending | Select-Object -First 4 | ForEach-Object { '{0} {1:N0}s' -f $_.ProcessName,$_.CPU }) -join ', '
    $ev=@(Get-WinEvent -FilterHashtable @{LogName='System';Level=1,2;StartTime=$t0} -MaxEvents 3 -ErrorAction SilentlyContinue | ForEach-Object { '{0} {1}' -f $_.ProviderName,$_.Id }) -join ', '
    $f=('cpu {0} %; free memory {1:N0} MB; started {2:HH:mm:ss}; real-time {3}; definitions {4}; Defender reports since the start {5}; Defender process {6:N0} s, {7:N0} MB; most processor time: {8}; system errors since the start: {9}' -f $cpu,($os.FreePhysicalMemory/1024),$os.LastBootUpTime,$rt,$defs,$det,$(if($mp){$mp.CPU}else{-1}),$(if($mp){$mp.WorkingSet64/1MB}else{-1}),$top,$(if($ev){$ev}else{'none'}))
    if($Mode -eq 'with'){
        $exe=Join-Path $Dir 'YUMRAM.exe'; $log=Join-Path $Dir 'YUMRAM.log'; $ll=0; $lb=0
        try{ $fs=New-Object IO.FileStream($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); try{ $lb=$fs.Length }finally{ $fs.Close() } }catch{}
        $f=('YUMRAM running {0}; YUMRAM.exe there {1}; its log {2:N0} bytes; ' -f (Yum-Count),(Test-Path -LiteralPath $exe),$lb)+$f
    }
    return $f
}
switch($Stage){
'build'{
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $o=& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $App 'Tools\Build-Release.ps1') -OutDir $Bld 2>&1; $x=$LASTEXITCODE
    $v=([IO.File]::ReadAllText((Join-Path $App 'VERSION'))).Trim(); $setup=Join-Path $Bld "YUMRAM-Setup-$v.exe"
    Note ('build exit {0} after {1:N0} s; version {2}; setup there {3}; {4}' -f $x,$sw.Elapsed.TotalSeconds,$v,(Test-Path -LiteralPath $setup),(Facts))
    if($x -or -not (Test-Path -LiteralPath $setup)){ $o | Select-Object -Last 8 | ForEach-Object { Write-Host $_ }; exit 1 }
}
'install'{
    [IO.File]::WriteAllText($T0File,(Get-Date).ToString('o')); [IO.File]::WriteAllText($FirstFile,(Get-Date).ToString('o'))
    $setup=@(Get-ChildItem -LiteralPath $Bld -Filter 'YUMRAM-Setup-*.exe')[0].FullName
    $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$Dir",'/NoLaunch') -WorkingDirectory $Bld -PassThru; try{ [void]$p.Handle }catch{}
    $done=$p.WaitForExit(180000); $code=$(if($done){ $p.ExitCode }else{ 'none (3 minutes)' }); if(-not $done){ try{ Stop-Process -Id $p.Id -Force }catch{} }
    $exe=Join-Path $Dir 'YUMRAM.exe'
    Note ('setup exit {0}; {1}' -f $code,(Facts))
    if(-not $done -or $code -ne 0 -or -not (Test-Path -LiteralPath $exe)){ exit 1 }
    [IO.File]::WriteAllText((Join-Path $Dir 'config.json'),'{"ElevationMode":"Never","UpdateCheckEnabled":false}')
}
'start'{
    $id=[Security.Principal.WindowsIdentity]::GetCurrent(); $adm=(New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    [IO.File]::WriteAllText($T0File,(Get-Date).ToString('o'))
    $p=Start-Process -FilePath (Join-Path $Dir 'YUMRAM.exe') -WorkingDirectory $Dir -PassThru
    Start-Sleep -Seconds 20
    Note ('started with administrator rights {0}; after 20 s: {1}' -f $adm,(Facts))
}
'mark'{
    [IO.File]::WriteAllText($T0File,(Get-Date).ToString('o')); [IO.File]::WriteAllText($FirstFile,(Get-Date).ToString('o'))
    Note ('no YUMRAM file on this machine; the minutes start now: {0}' -f (Facts))
}
'minute'{
    $t0=[datetime]::Parse([IO.File]::ReadAllText($T0File)); $at=$t0.AddMinutes($N); $wait=($at-(Get-Date)).TotalSeconds
    if($wait -gt 0){ Start-Sleep -Seconds ([int][Math]::Min($wait,90)) }
    Note ('{0:N0} s after the start: {1}' -f ((Get-Date)-$t0).TotalSeconds,(Facts))
    if($Mode -eq 'with' -and (Yum-Count) -lt 1){ exit 1 }
}
'end'{
    $t0=Get-Date; try{ $t0=[datetime]::Parse([IO.File]::ReadAllText($FirstFile)) }catch{}
    $f=Facts
    if($Mode -eq 'with'){ Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$Dir*" -or [string]$_.ExecutablePath -like "$Dir*" } | ForEach-Object { try{ Stop-Process -Id $_.ProcessId -Force }catch{} } }
    $names=@(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $t0.AddSeconds(-2) } | ForEach-Object { $n='ThreatID '+$_.ThreatID; try{ $n=[string](Get-MpThreat -ThreatID $_.ThreatID -ErrorAction Stop).ThreatName }catch{}; '{0} on {1}' -f $n,((($_.Resources | Select-Object -First 2) -join ',') -replace [regex]::Escape($W),'<work>') })
    Note ('END, the machine is still here after {0:N0} s; Defender reports: {1}; {2}; samples not sent; not equal to a home PC with Windows'' defaults' -f ((Get-Date)-$t0).TotalSeconds,$(if($names.Count){$names -join ' | '}else{'none'}),$f)
}
}
