#requires -Version 5.1
# One-off (Engineering, 2026-12-22), GitHub's machines only. On about 1 of 20 starts the regular timer of YUMRAM's window
# stops a few seconds after the start, while the window still answers. This starts YUMRAM several times and, when the timer
# stopped, reads the timer's own state inside that YUMRAM (with PowerShell's own debugging connection).
# -Zip: the YUMRAM zip to test. Nothing is shared: "Share my game results" is answered No in the settings used here.
param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Row,[Parameter(Mandatory=$true)][string]$Out,[int]$Starts=8,[int]$WatchSeconds=70)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
[void](New-Item -ItemType Directory -Path $Out -Force)
$report=Join-Path $Out 'report.txt'
function Say([string]$Text){ $line='[{0}] {1} | {2}' -f (Get-Date -Format 'HH:mm:ss'),$Row,$Text; Write-Host $line; Add-Content -LiteralPath $report -Value $line -Encoding UTF8 }

# Runs inside YUMRAM, on a runspace of its own. -Try: also ask the window's thread to do two empty pieces of work.
$look={
    param([bool]$Try)
    $any=[Reflection.BindingFlags]'Instance,Static,Public,NonPublic'
    $simple={ param($o)
        $out=@()
        foreach($f in $o.GetType().GetFields([Reflection.BindingFlags]'Instance,Public,NonPublic')){
            $v=$null; try{ $v=$f.GetValue($o) }catch{ continue }
            if($null -eq $v){ $out+=('{0}=null' -f $f.Name) }
            elseif($v -is [ValueType] -or $v -is [string]){ $out+=('{0}={1}' -f $f.Name,$v) }
        }
        $out -join ' '
    }
    $r1=Get-Runspace -Id 1
    try{ 'calls: {0}' -f (@($r1.Debugger.GetCallStack() | ForEach-Object { '{0} ({1})' -f $_.FunctionName,$_.GetScriptLocation() }) -join ' < ') }catch{ 'calls not readable: '+$_.Exception.Message }
    'clock: TickCount={0} now={1:HH:mm:ss.fff}' -f [Environment]::TickCount,(Get-Date)
    # $script:Yum of the window's runspace
    $yum=$null
    try{
        $ec=$null; foreach($n in 'ExecutionContext','GetExecutionContext'){ if($null -eq $ec){ $pr=$r1.GetType().GetProperty($n,$any); if($pr){ $ec=$pr.GetValue($r1,$null) } } }
        $ss=$ec.GetType().GetProperty('EngineSessionState',$any).GetValue($ec,$null)
        foreach($scopeName in 'CurrentScope','ScriptScope','GlobalScope'){
            $sc=$ss.GetType().GetProperty($scopeName,$any).GetValue($ss,$null)
            while($null -ne $sc -and $null -eq $yum){
                $vars=$sc.GetType().GetProperty('Variables',$any).GetValue($sc,$null)
                if($vars.ContainsKey('Yum')){ $yum=$vars['Yum'].Value }
                $sc=$sc.GetType().GetProperty('Parent',$any).GetValue($sc,$null)
            }
            if($null -ne $yum){ break }
        }
    }catch{ 'settings table not readable: '+$_.Exception.Message }
    $timer=$null; $disp=$null
    if($null -ne $yum){
        $timer=$yum['UiTimer']; try{ $disp=$timer.Dispatcher }catch{}
        $lag=$yum['UiLagProbe']; if($lag){ 'probe timer: ticks={0} last={1} clock={2} worst={3}' -f $lag.Ticks,$lag.Last,$lag.Clock.ElapsedMilliseconds,$lag.Worst }
        $t=@(); foreach($k in @($yum.Keys)){ $v=$yum[$k]; if($v -is [datetime] -and $v.Year -gt 2020){ $t+=[pscustomobject]@{K=$k;V=$v} } }
        'last steps: '+((@($t | Sort-Object V -Descending | Select-Object -First 24) | ForEach-Object { '{0}={1:HH:mm:ss.fff}' -f $_.K,$_.V }) -join ' ')
        'guard: tried={0} problem={1}; update: check={2} auto={3}; startup watch={4}' -f $yum['RansomGuardTried'],$yum['RansomGuardProblem'],($null -ne $yum['UpdateCheckPs']),$yum['UpdateState'],($null -ne $yum['StartupWatch'])
    }else{ 'settings table not found' }
    if($null -eq $disp){
        try{ foreach($w in [Windows.Threading.Dispatcher].GetField('_dispatchers',$any).GetValue($null)){ $d=$w.Target; if($d -and $d.Thread.IsAlive -and $null -eq $disp){ $disp=$d } } }catch{ 'dispatcher list: '+$_.Exception.Message }
    }
    if($null -ne $timer){
        'window timer: enabled={0} interval={1} {2}' -f $timer.IsEnabled,$timer.Interval,(& $simple $timer)
        $op=$timer.GetType().GetField('_operation',$any).GetValue($timer)
        if($op){ 'window timer''s waiting work: status={0} priority={1}' -f $op.Status,$op.Priority }
    }
    if($null -ne $disp){
        'dispatcher: {0}' -f (& $simple $disp)
        try{ $q=$disp.GetType().GetField('_queue',$any).GetValue($disp); 'queue: highest waiting priority={0}' -f $q.GetType().GetProperty('MaxPriority',$any).GetValue($q,$null) }catch{ 'queue: '+$_.Exception.Message }
        try{ foreach($x in @($disp.GetType().GetField('_timers',$any).GetValue($disp))){ '  timer in the list: same={0} {1}' -f [object]::ReferenceEquals($x,$timer),(& $simple $x) } }catch{ 'timers: '+$_.Exception.Message }
        try{ 'thread: {0}' -f ((Get-Process -Id $PID).Threads | Where-Object { $_.Id -eq $yum['UiThreadId'] } | Select-Object -First 1 | Out-String).Trim() }catch{}
        if($Try){
            $act=[Action][Delegate]::CreateDelegate([Action],[Threading.Thread].GetMethod('MemoryBarrier'))
            $a=$disp.BeginInvoke([Windows.Threading.DispatcherPriority]::Input,$act); $b=$disp.BeginInvoke([Windows.Threading.DispatcherPriority]::Background,$act)
            Start-Sleep -Seconds 3
            'asked to do empty work: input={0} background={1}' -f $a.Status,$b.Status
        }
    }
}
function Get-WindowState([int]$ProcessId,[bool]$Try){
    $rs=$null; $ps=$null
    try{
        $ci=New-Object System.Management.Automation.Runspaces.NamedPipeConnectionInfo -ArgumentList $ProcessId
        $ci.OpenTimeout=15000
        $rs=[runspacefactory]::CreateRunspace($ci); $rs.Open()
        $ps=[powershell]::Create(); $ps.Runspace=$rs
        [void]$ps.AddScript($look.ToString()).AddArgument($Try)
        $h=$ps.BeginInvoke()
        if(-not $h.AsyncWaitHandle.WaitOne(30000)){ return @('no answer in 30 s') }
        return @(@($ps.EndInvoke($h) | ForEach-Object { [string]$_ })+@($ps.Streams.Error | Select-Object -First 5 | ForEach-Object { 'error: '+[string]$_ }))
    }catch{ return @('not readable: '+$_.Exception.Message) }
    finally{ if($ps){ try{ $ps.Dispose() }catch{} }; if($rs){ try{ $rs.Dispose() }catch{} } }
}

$dir=Join-Path $Out 'app'
Expand-Archive -LiteralPath $Zip -DestinationPath $dir -Force
$exe=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'YUMRAM.exe' | Select-Object -First 1)[0]
$root=$exe.DirectoryName
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$false;CommunityShareAsked=$true}
[IO.File]::WriteAllText((Join-Path $root 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
$logFile=Join-Path $root 'YUMRAM.log'
$desktop=@(Get-Process explorer -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -First 1)
Say ('machine {0}, {1} processors, desktop started {2}' -f [Environment]::OSVersion.Version,[Environment]::ProcessorCount,$(if($desktop.Count){'{0:N0} s ago' -f ((Get-Date)-$desktop[0].StartTime).TotalSeconds}else{'not found'}))
function Get-NewLines([int]$Skip){ if(Test-Path -LiteralPath $logFile){ @(Get-Content -LiteralPath $logFile | Select-Object -Skip $Skip) } }

$frozen=0; $ran=0; $compared=$false
foreach($n in 1..$Starts){
    $before=@(Get-NewLines 0).Count
    $age=$(if($desktop.Count){[int]((Get-Date)-$desktop[0].StartTime).TotalSeconds}else{-1})
    Start-Process -FilePath $exe.FullName -WorkingDirectory $root | Out-Null
    $app=$null; $sw=[Diagnostics.Stopwatch]::StartNew()
    while($sw.Elapsed.TotalSeconds -lt 60 -and $null -eq $app){
        Start-Sleep 1
        $app=@(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$root*YUMRAM.ps1*" } | Select-Object -First 1)[0]
    }
    if($null -eq $app){ Say ('start {0}: YUMRAM did not start' -f $n); continue }
    $ran++
    # The window starts the ransomware guard 20 s after its timer began: the sign that the timer goes on.
    $w=[Diagnostics.Stopwatch]::StartNew(); $guard=0
    while($w.Elapsed.TotalSeconds -lt $WatchSeconds -and $guard -eq 0){ Start-Sleep 3; $guard=@(Get-NewLines $before | Where-Object { $_ -match 'Ransomware guard on' }).Count }
    $new=@(Get-NewLines $before)
    $p=Get-Process -Id $app.ProcessId -ErrorAction SilentlyContinue
    $answers=$(if($p){ [string]$p.Responding }else{ 'process gone' })
    $stuck=($guard -eq 0 -or $answers -ne 'True'); if($stuck){ $frozen++ }
    Say ('start {0}: {1} | {2} s after the desktop | window answers {3} | 20 s step done {4} | last log line: {5}' -f $n,$(if($stuck){'FROZEN'}else{'went on'}),$age,$answers,($guard -gt 0),$(if($new.Count){([string]$new[-1]).Substring(0,[math]::Min(110,([string]$new[-1]).Length))}else{'none'}))
    if($stuck -or -not $compared){
        if(-not $stuck){ $compared=$true }
        foreach($l in $new){ Say ('   log {0}' -f ([string]$l).Substring(0,[math]::Min(170,([string]$l).Length))) }
        foreach($l in @(Get-WindowState $app.ProcessId $false)){ Say ('   A {0}' -f $l) }
        Start-Sleep 4
        foreach($l in @(Get-WindowState $app.ProcessId $true)){ Say ('   B {0}' -f $l) }
        if($stuck){
            Start-Sleep 25
            foreach($l in @(Get-WindowState $app.ProcessId $false)){ Say ('   C {0}' -f $l) }
            foreach($l in @(Get-NewLines ($before+$new.Count))){ Say ('   log after the empty work: {0}' -f ([string]$l).Substring(0,[math]::Min(170,([string]$l).Length))) }
        }
    }
    foreach($x in @(Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$root*" -or [string]$_.ExecutablePath -like "$root*" })){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }
    Start-Sleep 4
}
Say ('RESULT: {0} of {1} starts frozen' -f $frozen,$ran)
if(Test-Path -LiteralPath $logFile){ Copy-Item -LiteralPath $logFile -Destination (Join-Path $Out 'YUMRAM.log') -Force }
exit 0
