#requires -Version 5.1
# YUMRAM QA (27 Dec 2026, CEO go of 27 Dec for line 111): does GitHub's Windows 11 machine get lost when YUMRAM runs
# with administrator rights and real-time protection on? Run 52003368099 lost its machine once, in one long step.
# Here the same work is cut into short steps; every minute is its own step and sends one line out, so a lost machine
# tells where it was. -Mode without: the same minutes with no YUMRAM file on the machine at all.
# GitHub's machines only. Nothing is stored; no file goes anywhere; samples are never sent (read back in the workflow).
# 28 Dec 2026 (CEO D-207): -Stage setting does ONE of the three things the one-step test does before YUMRAM is installed
# (excl = the machine's exclusions removed; cloud = cloud and unwanted-program protection on; file = the harmless
# anti-virus test file), so that three machines each show whether that one thing alone is enough to lose the machine.
param([ValidateSet('with','without')][string]$Mode='with',[ValidateSet('build','setting','install','start','mark','look','minute','end')][string]$Stage='minute',[int]$N=0,[string]$Label='',[string]$App='',[ValidateSet('none','excl','cloud','file')][string]$Setting='none')
$ErrorActionPreference='Stop'
if(-not $env:GITHUB_ACTIONS){ throw 'GitHub machines only: this never runs on a person''s PC.' }
$W=Join-Path $env:RUNNER_TEMP 'aw'; if(-not (Test-Path -LiteralPath $W)){ New-Item -ItemType Directory -Path $W | Out-Null }
$Dir=Join-Path $W 'i'; $Bld=Join-Path $W 'b'; $T0File=Join-Path $W 't0.txt'; $FirstFile=Join-Path $W 'first.txt'
function Note([string]$t){ $t=($t -replace [regex]::Escape($W),'<work>') -replace "[\r\n]+",' '; Write-Host ('::notice title=QA 111 {0} {1} {2}{3}::{4}' -f $Mode,$Label,$Stage,$(if($N){" $N"}else{''}),$t) }
function Yum-Count{ return @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$Dir*YUMRAM.ps1*" }).Count }
# 28 Dec 2026 (line 111): numbers only, no names and no log text. How many lines YUMRAM's own log has about its guard, how many of
# them are alarms, and how many programs are paused on the machine (Windows pauses store apps by itself, so the number before
# YUMRAM starts is the base); whether one of the test runner's own programs is among them.
function Guard-Lines([string]$log){
    $g=@(); try{ $fs=New-Object IO.FileStream($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]'ReadWrite, Delete')); try{ $sr=New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8,$true); $g=@($sr.ReadToEnd() -split "`r?`n" | Where-Object { $_ -match '(?i)ransom' }) }finally{ $fs.Dispose() } }catch{}
    $al=@($g | Where-Object { $_ -match '(?i)alarm' }).Count; $pt=@($g | Where-Object { $_ -match '(?i)paused: True' }).Count; $pf=@($g | Where-Object { $_ -match '(?i)paused: False' }).Count
    $held=@(); try{ $held=@(Get-Process | Where-Object { $_.Id -gt 4 -and $_.Threads.Count -gt 0 -and -not @($_.Threads | Where-Object { $_.ThreadState -ne 'Wait' -or $_.WaitReason -ne 'Suspended' }).Count } | ForEach-Object { $_.ProcessName }) }catch{}
    $run=@($held | Where-Object { $_ -match '(?i)^(Runner\.|provisioner|hosted|powershell|pwsh|cmd|bash|conhost|node)' }).Count
    return ('guard lines in the log {0}, alarms {1}, saying paused yes {2}, no {3}; programs paused on the machine {4}, of them the test runner''s own {5}; ' -f $g.Count,$al,$pt,$pf,$held.Count,$run)
}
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
        $f=(Guard-Lines $log)+$f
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
'setting'{
    [IO.File]::WriteAllText($FirstFile,(Get-Date).ToString('o')); $t0=Get-Date
    function Get-Ex($p){ return @(@($p.ExclusionPath)+@($p.ExclusionExtension)+@($p.ExclusionProcess) | Where-Object { $_ }).Count }
    $p0=Get-MpPreference; $what='nothing changed'
    if($Setting -eq 'excl'){
        foreach($x in @($p0.ExclusionPath)){ if($x){ Remove-MpPreference -ExclusionPath $x } }
        foreach($x in @($p0.ExclusionExtension)){ if($x){ Remove-MpPreference -ExclusionExtension $x } }
        foreach($x in @($p0.ExclusionProcess)){ if($x){ Remove-MpPreference -ExclusionProcess $x } }
        $what='the machine''s exclusions removed, nothing else'
    } elseif($Setting -eq 'cloud'){
        Set-MpPreference -DisableBlockAtFirstSeen $false -MAPSReporting Advanced -SubmitSamplesConsent NeverSend -PUAProtection Enabled
        $what='cloud protection and unwanted-program protection switched on, nothing else'
    } elseif($Setting -eq 'file'){
        $ctl=Join-Path $W 'control'; if(-not (Test-Path -LiteralPath $ctl)){ New-Item -ItemType Directory -Path $ctl | Out-Null }
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $ef=Join-Path $ctl 'eicar.com'; $how=''
        try{ $wr=Invoke-WebRequest -Uri 'https://secure.eicar.org/eicar.com' -OutFile $ef -UseBasicParsing -PassThru -TimeoutSec 30; $how=('downloaded (HTTP {0})' -f [int]$wr.StatusCode) }catch{ $how=('download failed ({0})' -f $_.Exception.Message) }
        $sw=[Diagnostics.Stopwatch]::StartNew(); $hit=0; $ev=0; $read=$false
        while($sw.Elapsed.TotalSeconds -lt 120 -and -not ($hit -or $ev)){
            Start-Sleep 2
            $hit=@(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $t0.AddSeconds(-2) -and (($_.Resources -join ';') -match 'eicar') }).Count
            $ev=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational';Id=1116,1117;StartTime=$t0.AddSeconds(-2)} -ErrorAction SilentlyContinue | Where-Object { $_.Message -match '(?i)eicar' }).Count
            if(-not $read -and $sw.Elapsed.TotalSeconds -ge 20 -and -not ($hit -or $ev)){ $read=$true; try{ [void][IO.File]::ReadAllBytes($ef) }catch{} }
        }
        $what=('the harmless anti-virus test file only: {0}; caught by real-time protection {1} after {2:N0} s' -f $how,[bool]($hit -or $ev),$sw.Elapsed.TotalSeconds)
    }
    $p=Get-MpPreference
    Note ('ONE SETTING ({0}): {1}. Before: exclusions {2}, cloud setting {3}, unwanted-program protection {4}. Now: exclusions {5}, cloud setting {6}, unwanted-program protection {7}, sample sending {8} (2 = never send). {9}' -f $Setting,$what,(Get-Ex $p0),$p0.MAPSReporting,$p0.PUAProtection,(Get-Ex $p),$p.MAPSReporting,$p.PUAProtection,$p.SubmitSamplesConsent,(Facts))
    if("$($p.SubmitSamplesConsent)" -ne '2'){ Note 'sample sending no longer reads 2: stopping'; exit 1 }
}
'install'{
    [IO.File]::WriteAllText($T0File,(Get-Date).ToString('o')); if(-not (Test-Path -LiteralPath $FirstFile)){ [IO.File]::WriteAllText($FirstFile,(Get-Date).ToString('o')) }
    $setup=@(Get-ChildItem -LiteralPath $Bld -Filter 'YUMRAM-Setup-*.exe')[0].FullName
    $p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$Dir",'/NoLaunch') -WorkingDirectory $Bld -PassThru; try{ [void]$p.Handle }catch{}
    $done=$p.WaitForExit(180000); $code=$(if($done){ $p.ExitCode }else{ 'none (3 minutes)' }); if(-not $done){ try{ Stop-Process -Id $p.Id -Force }catch{} }
    $exe=Join-Path $Dir 'YUMRAM.exe'
    Note ('setup exit {0}; {1}' -f $code,(Facts))
    if(-not $done -or $code -ne 0 -or -not (Test-Path -LiteralPath $exe)){ exit 1 }
    # 28 Dec (line 111, guard-off form): with QA_GUARD=off the ransomware guard is switched off in YUMRAM's own settings file
    # before the first start (the same value the Security page's tick box writes), nothing else differs.
    $cfg='{"ElevationMode":"Never","UpdateCheckEnabled":false}'; if($env:QA_GUARD -eq 'off'){ $cfg='{"ElevationMode":"Never","UpdateCheckEnabled":false,"RansomGuard":false}' }
    [IO.File]::WriteAllText((Join-Path $Dir 'config.json'),$cfg)
    Note ('settings file before the first start: ransomware guard {0}' -f $(if($env:QA_GUARD -eq 'off'){ 'SWITCHED OFF' }else{ 'left at its default (on)' }))
}
'start'{
    $id=[Security.Principal.WindowsIdentity]::GetCurrent(); $adm=(New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    [IO.File]::WriteAllText($T0File,(Get-Date).ToString('o'))
    $p=Start-Process -FilePath (Join-Path $Dir 'YUMRAM.exe') -WorkingDirectory $Dir -PassThru
    Start-Sleep -Seconds 20
    $ses=@(Get-Process -Name Runner.Listener,Runner.Worker,provisioner,powershell,YUMRAM -ErrorAction SilentlyContinue | ForEach-Object { '{0} session {1}' -f $_.ProcessName,$_.SessionId } | Sort-Object -Unique) -join ', '
    Note ('sessions: {0}; this step runs in session {1}' -f $ses,[Diagnostics.Process]::GetCurrentProcess().SessionId)
    Note ('started with administrator rights {0}; after 20 s: {1}' -f $adm,(Facts))
}
'mark'{
    [IO.File]::WriteAllText($T0File,(Get-Date).ToString('o')); [IO.File]::WriteAllText($FirstFile,(Get-Date).ToString('o'))
    Note ('no YUMRAM file on this machine; the minutes start now: {0}' -f (Facts))
}
'look'{
    $t0=[datetime]::Parse([IO.File]::ReadAllText($T0File)); $wait=($t0.AddSeconds($N)-(Get-Date)).TotalSeconds
    if($wait -gt 0){ Start-Sleep -Seconds ([int][Math]::Min($wait,60)) }
    Note ('{0:N0} s after the start: {1}' -f ((Get-Date)-$t0).TotalSeconds,(Facts))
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
