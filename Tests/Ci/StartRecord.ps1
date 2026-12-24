#requires -Version 5.1
# QA, 24 Dec 2026: many plain starts; when one doesn't get going, write down from outside where it stands.
# GITHUB'S MACHINES ONLY. No page is opened and nothing in YUMRAM is changed. Only YUMRAM's own processes are looked at.
#   a start is fine when, within 75 s, YUMRAM's log has its "Start check" line and "Ransomware guard on"
#   not fine: the log's end, each thread's state and what it waits for, the processes it started, and - through PowerShell's own
#   door for this (NamedPipeConnectionInfo) - the script line each part of YUMRAM is on. The same again two minutes later.
#   CONTROL: the second start is written down the same way although it is fine, so the record itself is shown to work.
# Needs GuardStatus5290.ps1 next to it.
param([Parameter(Mandatory=$true)][string]$Out,[int]$Minutes=200,[int]$MaxStarts=400,[int]$Good=2)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ throw 'GitHub machines only.' }
New-Item -ItemType Directory -Path $Out -Force | Out-Null; $Out=(Resolve-Path -LiteralPath $Out).Path
$script:Rows=New-Object Collections.Generic.List[object]; $script:ReaderErrors=0; $script:WindowSilent=0
$src=Join-Path $PSScriptRoot 'GuardStatus5290.ps1'; $tk=$null; $er=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($src,[ref]$tk,[ref]$er); if($er.Count){ throw 'GuardStatus5290.ps1 does not parse' }
$have=$ast.FindAll({$args[0] -is [Management.Automation.Language.FunctionDefinitionAst]},$true)
foreach($n in 'Say','Result','Read-LogShared','Get-LogSince','Get-YumProcs','Remove-Decoys','Get-WindowAnswer','Move-Pointer','Move-PointerToTaskbar'){ $x=@($have | Where-Object { $_.Name -eq $n })[0]; if(-not $x){ throw "no function $n" }; . ([scriptblock]::Create($x.Extent.Text)) }
foreach($l in [IO.File]::ReadAllLines($src)){ if($l -match '^Add-Type '){ . ([scriptblock]::Create($l)) } }

$ask=Join-Path $Out 'ask.ps1'
[IO.File]::WriteAllText($ask,'param([int]$Target)
$ErrorActionPreference="Stop"
try{
  $c=New-Object Management.Automation.Runspaces.NamedPipeConnectionInfo($Target); $c.OpenTimeout=20000
  $r=[runspacefactory]::CreateRunspace($c); $r.Open(); $p=[powershell]::Create(); $p.Runspace=$r
  [void]$p.AddScript({ foreach($x in @(Get-Runspace)){ "PART {0}: {1}, {2}" -f $x.Id,$x.RunspaceStateInfo.State,$x.RunspaceAvailability; try{ $n=0; foreach($f in @($x.Debugger.GetCallStack())){ $n++; if($n -le 12){ "   {0}:{1} in {2}" -f $f.ScriptName,$f.ScriptLineNumber,$f.FunctionName } }; if(-not $n){ "   no script line" } }catch{ "   not read: "+$_.Exception.Message } } }.ToString())
  foreach($l in $p.Invoke()){ [Console]::WriteLine([string]$l) }; foreach($e in $p.Streams.Error){ [Console]::WriteLine("NOT READ: "+$e) }; $r.Close()
}catch{ $e=$_.Exception; while($e.InnerException){ $e=$e.InnerException }; [Console]::WriteLine("NO ANSWER: "+$e.GetType().Name+" "+$e.Message) }',(New-Object Text.UTF8Encoding $false))
$dir=Join-Path $env:LOCALAPPDATA 'QaStartRecord\YUMRAM'; $logf=Join-Path $dir 'YUMRAM.log'
function Hide-Path([string]$t){ return $t.Replace($dir,'<YUMRAM>').Replace($env:USERPROFILE,'<profile>') }
# True = the script lines were read.
function Write-Outside([string]$What){
    $all=@(Get-CimInstance Win32_Process); $ours=@(Get-YumProcs $dir); $read=$false
    Say ('{0}: {1} YUMRAM process(es); window {2}' -f $What,$ours.Count,(Get-WindowAnswer @($ours | ForEach-Object { [int]$_.ProcessId })).Text)
    foreach($o in $ours){
        $id=[int]$o.ProcessId; $q=Get-Process -Id $id -ErrorAction SilentlyContinue; if(-not $q){ continue }
        Say ('{0}: {1} {2}: processor time {3:N1} s, {4} threads, {5} handles, {6:N0} MB' -f $What,$o.Name,$id,$q.TotalProcessorTime.TotalSeconds,$q.Threads.Count,$q.HandleCount,($q.WorkingSet64/1MB))
        $t=@(foreach($h in $q.Threads){ try{ '{0} {1}{2} {3:N2}s' -f $h.Id,$h.ThreadState,$(if([string]$h.ThreadState -eq 'Wait'){ '/'+$h.WaitReason }),$h.TotalProcessorTime.TotalSeconds }catch{} }); Say ('{0}: {1} threads: {2}' -f $What,$id,($t -join '; '))
        foreach($k in @($all | Where-Object { [int]$_.ParentProcessId -eq $id })){ $cl=Hide-Path ([string]$k.CommandLine); Say ('{0}: {1} started {2} {3}: {4}' -f $What,$id,$k.Name,$k.ProcessId,$cl.Substring(0,[Math]::Min(200,$cl.Length))) }
        if([string]$o.Name -ne 'powershell.exe'){ continue }
        $f=Join-Path $Out "ask-$id.txt"; $a=Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Target {1}' -f $ask,$id) -PassThru -WindowStyle Hidden -RedirectStandardOutput $f
        if(-not $a.WaitForExit(60000)){ Say ('{0}: {1} gave no script lines within 60 s' -f $What,$id); try{ $a.Kill() }catch{} }
        foreach($l in @(Get-Content -LiteralPath $f -ErrorAction SilentlyContinue)){ if($l -match '^PART '){ $read=$true }; $l=Hide-Path $l; Say ('{0}: {1}' -f $What,$l.Substring(0,[Math]::Min(400,$l.Length))) }
    }
    return $read
}

$setup=$env:SETUP; if(-not $setup -or -not (Test-Path -LiteralPath $setup)){ throw 'no built setup' }
$os=Get-CimInstance Win32_OperatingSystem; Say ('Machine: {0} build {1}; {2}; setup SHA-256 {3}, built here' -f $os.Caption,$os.BuildNumber,$env:APP_COMMIT,(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant())
try{ $mp=Get-MpComputerStatus -ErrorAction Stop; Say ('DEFENDER real-time protection on: {0}; definitions {1}' -f $mp.RealTimeProtectionEnabled,$mp.AntivirusSignatureVersion) }catch{ Say ('DEFENDER state not read: '+$_.Exception.Message) }
$p=Start-Process -FilePath $setup -ArgumentList @('/S',"/D=$dir",'/NoLaunch') -PassThru; if(-not $p.WaitForExit(300000)){ throw 'setup did not finish in 5 min' }; if($p.ExitCode -ne 0){ throw ('setup exit {0}' -f $p.ExitCode) }
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityShareAsked=$true;CommunityShareResults=$false;StartMonitoringAutomatically=$false;ViewMode='Detailed';CloseToBackground=$false}
[IO.File]::WriteAllText((Join-Path $dir 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))

$tried=0; $fine=0; $stuck=0; $slow=0; $all=[Diagnostics.Stopwatch]::StartNew(); Move-PointerToTaskbar
for($i=1;$i -le $MaxStarts -and $all.Elapsed.TotalMinutes -lt $Minutes -and $stuck -lt 5;$i++){
    try{
        Remove-Decoys; $t0=Get-Date; Start-Process -FilePath (Join-Path $dir 'YUMRAM.exe') -WorkingDirectory $dir | Out-Null; $tried++; $ok=$false
        foreach($w in 34,6,8,12,15){ Start-Sleep $w; $log=@(Get-LogSince $logf $t0); if(@($log | Where-Object { $_ -match 'Start check: ' }).Count -and @($log | Where-Object { $_ -match 'Ransomware guard on' }).Count){ $ok=$true; break } }
        if($ok){ $fine++; if($i -eq $Good){ $r=@(Write-Outside "CONTROL S$i")[-1]; Result 'CONTROL' ([bool]$r) 'the script lines of a start that is fine could be read (else a stuck one says nothing)' } }
        else{
            foreach($x in @($log | Select-Object -Last 40)){ $x=Hide-Path $x; Say ('S{0}: LOG {1}' -f $i,$x.Substring(0,[Math]::Min(300,$x.Length))) }
            [void](Write-Outside "S$i"); Start-Sleep 120; $log=@(Get-LogSince $logf $t0); [void](Write-Outside "S$i two minutes later")
            if(@($log | Where-Object { $_ -match 'Start check: ' }).Count -and @($log | Where-Object { $_ -match 'Ransomware guard on' }).Count){ $slow++; Say "S${i}: late, but it got going" }else{ $stuck++; Result "START-$i" $false ('not going after more than three minutes; last line of the log: '+$(if($log.Count){ Hide-Path ([string]$log[-1]) }else{ 'none' })) }
        }
        $ids=@(Get-YumProcs $dir | ForEach-Object { [int]$_.ProcessId }); foreach($m in @(Get-Process -Id $ids -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })){ [void]$m.CloseMainWindow() }
        $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt 20 -and @(Get-YumProcs $dir).Count){ Start-Sleep 1 }
        if(@(Get-YumProcs $dir).Count){ Say "S${i}: didn't close when asked" }
    }catch{ Result "S$i" $false ('error: '+$_.Exception.Message) }
    finally{ foreach($q in @(Get-YumProcs $dir)){ try{ Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue }catch{} }; Start-Sleep 2 }
    if($i % 20 -eq 0){ Say ('so far: {0} starts, {1} fine, {2} late, {3} stuck; {4:N0} minutes' -f $tried,$fine,$slow,$stuck,$all.Elapsed.TotalMinutes) }
}
Remove-Decoys; if(Test-Path -LiteralPath $logf){ Copy-Item -LiteralPath $logf -Destination (Join-Path $Out 'YUMRAM.log') -Force }
Say ('COUNT: starts {0}, fine {1}, late {2}, stuck {3}; {4:N0} minutes' -f $tried,$fine,$slow,$stuck,$all.Elapsed.TotalMinutes)
$bad=@($script:Rows | Where-Object { -not $_.Pass }).Count; Say ('SUMMARY: {0} rows, {1} failed' -f $script:Rows.Count,$bad); if($bad){ exit 1 }; exit 0
