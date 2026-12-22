#requires -Version 5.1
# One-off (Engineering, 2026-12-22), GitHub's machines only: does YUMRAM notice by itself that its window's regular work has
# stopped, and start it again?  The window is stopped with the real cause of Q-021, brought about on purpose: a timer with
# the longest possible wait (what .NET starts for an open tooltip) begins while the window's other timers are overdue. It
# stays there, as if the tooltip stays open. Nothing else is touched after that; YUMRAM's own log and turns are read.
#   W1  the ransomware guard is already on
#   W2  right after the start, before the ransomware guard: does the guard still come on?
# A deliberate state, not a natural one. A round in which the window did not stop is "NOT USABLE", never a pass.
param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Row,[Parameter(Mandatory=$true)][string]$Out,[int]$Rounds=3)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
[void](New-Item -ItemType Directory -Path $Out -Force)
$report=Join-Path $Out 'report.txt'
function Say([string]$Text){ $line='[{0}] {1} | {2}' -f (Get-Date -Format 'HH:mm:ss'),$Row,$Text; Write-Host $line; Add-Content -LiteralPath $report -Value $line -Encoding UTF8 }

# Runs inside YUMRAM, on a runspace of its own.
$inside={
    param([string]$Do)
    $any=[Reflection.BindingFlags]'Instance,Static,Public,NonPublic'
    $r1=Get-Runspace -Id 1
    $ec=$null; foreach($n in 'ExecutionContext','GetExecutionContext'){ if($null -eq $ec){ $pr=$r1.GetType().GetProperty($n,$any); if($pr){ $ec=$pr.GetValue($r1,$null) } } }
    $ss=$ec.GetType().GetProperty('EngineSessionState',$any).GetValue($ec,$null)
    $yum=$null
    foreach($scopeName in 'CurrentScope','ScriptScope','GlobalScope'){
        $sc=$ss.GetType().GetProperty($scopeName,$any).GetValue($ss,$null)
        while($null -ne $sc -and $null -eq $yum){
            $vars=$sc.GetType().GetProperty('Variables',$any).GetValue($sc,$null); if($vars.ContainsKey('Yum')){ $yum=$vars['Yum'].Value }
            $sc=$sc.GetType().GetProperty('Parent',$any).GetValue($sc,$null)
        }
    }
    if($null -eq $yum){ 'not yet: settings table'; return }
    $timer=$yum['UiTimer']; if($null -eq $timer -or $null -eq $yum['WindowTicks']){ 'not yet: window timer'; return }
    if($Do -eq 'turns'){ 'turns={0}' -f [long]$yum['WindowTicks']; return }
    if(-not ('YumStopOnPurpose' -as [type])){
        Add-Type -ReferencedAssemblies ([Windows.Threading.Dispatcher].Assembly.Location) -TypeDefinition @'
using System; using System.Threading; using System.Windows.Threading;
public static class YumStopOnPurpose {
    public static DispatcherTimer Tip; public static volatile bool Started;
    // Only when nothing else is waiting: a turn already in the queue would start its timer again and end the stop.
    public static void Go(Dispatcher d,int busyMs){
        Started=false;
        d.BeginInvoke(DispatcherPriority.ApplicationIdle,new Action(delegate{
            if(Tip!=null) Tip.Stop();
            Thread.Sleep(busyMs);
            Tip=new DispatcherTimer(DispatcherPriority.Normal); Tip.Interval=TimeSpan.FromMilliseconds(Int32.MaxValue); Tip.Start();
            Started=true;
        }));
    }
}
'@
    }
    [YumStopOnPurpose]::Go($timer.Dispatcher,2500)
    $sw=[Diagnostics.Stopwatch]::StartNew(); while(-not [YumStopOnPurpose]::Started -and $sw.Elapsed.TotalSeconds -lt 20){ Start-Sleep -Milliseconds 100 }
    'long timer started={0} after {1:N1} s' -f [YumStopOnPurpose]::Started,$sw.Elapsed.TotalSeconds
}
function Invoke-Inside([int]$ProcessId,[string]$Do){
    $rs=$null; $ps=$null
    try{
        $ci=New-Object System.Management.Automation.Runspaces.NamedPipeConnectionInfo -ArgumentList $ProcessId
        $ci.OpenTimeout=15000
        $rs=[runspacefactory]::CreateRunspace($ci); $rs.Open()
        $ps=[powershell]::Create(); $ps.Runspace=$rs
        [void]$ps.AddScript($inside.ToString()).AddArgument($Do)
        $h=$ps.BeginInvoke()
        if(-not $h.AsyncWaitHandle.WaitOne(40000)){ return 'no answer in 40 s' }
        return ((@($ps.EndInvoke($h) | ForEach-Object { [string]$_ })+@($ps.Streams.Error | Select-Object -First 3 | ForEach-Object { 'error: '+[string]$_ })) -join '; ')
    }catch{ return ('not reachable: '+$_.Exception.Message) }
    finally{ if($ps){ try{ $ps.Dispose() }catch{} }; if($rs){ try{ $rs.Dispose() }catch{} } }
}
function Get-Turns([int]$ProcessId){ $x=Invoke-Inside $ProcessId 'turns'; if($x -match 'turns=(\d+)'){ return [long]$Matches[1] }; return -1L }

$dir=Join-Path $Out 'app'
Expand-Archive -LiteralPath $Zip -DestinationPath $dir -Force
$exe=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'YUMRAM.exe' | Select-Object -First 1)[0]
$root=$exe.DirectoryName
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$false;CommunityShareAsked=$true}
[IO.File]::WriteAllText((Join-Path $root 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
$logFile=Join-Path $root 'YUMRAM.log'
# Read rarely and briefly: while any program has the log open, a line YUMRAM writes at that moment fails and is lost.
function Get-NewLines([int]$Skip){
    foreach($t in 1..40){
        try{
            $s=New-Object IO.FileStream($logFile,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]"ReadWrite,Delete")
            try{ $b=New-Object byte[] ([int]$s.Length); $n=$s.Read($b,0,$b.Length) }finally{ $s.Dispose() }
            return @([Text.Encoding]::UTF8.GetString($b,0,$n) -split "\r?\n" | Where-Object { $_ } | Select-Object -Skip $Skip)
        }catch{ if(-not (Test-Path -LiteralPath $logFile)){ return }; Start-Sleep -Milliseconds 50 }
    }
    throw "the log could not be read"
}
function Get-Count([int]$Skip,[string]$Pattern){ return @(Get-NewLines $Skip | Where-Object { $_ -cmatch $Pattern }).Count }
function Get-App { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { [string]$_.CommandLine -like "*$root*YUMRAM.ps1*" } | ForEach-Object { [int]$_.ProcessId }) }
function Stop-All { foreach($x in @(Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$root*" -or [string]$_.ExecutablePath -like "$root*" })){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }; Start-Sleep 4 }
function Wait-Line([int]$Skip,[string]$Pattern,[int]$Seconds){ $w=[Diagnostics.Stopwatch]::StartNew(); while($w.Elapsed.TotalSeconds -lt $Seconds){ if(Get-Count $Skip $Pattern){ return [int]$w.Elapsed.TotalSeconds }; Start-Sleep 4 }; return -1 }

$pass=0; $fail=0; $unusable=0
Say ('machine {0}' -f [Environment]::OSVersion.Version)
foreach($part in 'W1','W2'){
    foreach($round in 1..$Rounds){
        $name='{0}.{1}' -f $part,$round
        $skip=@(Get-NewLines 0).Count
        Start-Process -FilePath $exe.FullName -WorkingDirectory $root | Out-Null
        $app=0; $w=[Diagnostics.Stopwatch]::StartNew()
        while($app -eq 0 -and $w.Elapsed.TotalSeconds -lt 60){ $a=@(Get-App); if($a.Count -eq 1){ $app=$a[0] }else{ Start-Sleep -Milliseconds 500 } }
        if($app -eq 0){ Say ('NOT USABLE: {0}: YUMRAM did not start' -f $name); $unusable++; Stop-All; continue }
        if($part -eq 'W1'){ if((Wait-Line $skip 'Ransomware guard on' 120) -lt 0){ Say ('NOT USABLE: {0}: the guard did not come on by itself' -f $name); $unusable++; Stop-All; continue } }
        else{ while((Get-Turns $app) -lt 1 -and $w.Elapsed.TotalSeconds -lt 90){ Start-Sleep -Milliseconds 300 } }

        # Stop the window. A try counts only when no turn happens for 10 seconds afterwards.
        $stopped=$false
        foreach($try in 1..5){
            $said=Invoke-Inside $app 'stop'; $a=Get-Turns $app; Start-Sleep 10; $b=Get-Turns $app
            Say ('{0}: try {1}: {2}; turns {3} -> {4} in 10 s' -f $name,$try,$said,$a,$b)
            if($a -ge 0 -and $a -eq $b){ $stopped=$true; break }
        }
        $guardBefore=Get-Count $skip 'Ransomware guard on'
        if(-not $stopped -or ($part -eq 'W2' -and $guardBefore)){
            Say ('NOT USABLE: {0}: window stopped {1}, guard lines before that {2}' -f $name,$stopped,$guardBefore); $unusable++; Stop-All; continue
        }

        # From here on YUMRAM is left alone.
        $noticed=Wait-Line $skip 'Window timer: STOPPED' 150
        $again=Wait-Line $skip 'Window timer: running again' 30
        $guard=Wait-Line $skip 'Ransomware guard on' 60
        $c=Get-Turns $app; Start-Sleep 20; $d=Get-Turns $app
        $stops=Get-Count $skip 'Window timer: STOPPED'
        $h=$null; $lock=[Threading.Semaphore]::TryOpenExisting('Local\YUMRAM-RansomGuard',[ref]$h); if($h){ $h.Dispose() }
        foreach($l in @(Get-NewLines $skip | Where-Object { $_ -match 'Window timer|Ransomware guard' })){ Say ('   {0} log {1}' -f $name,([string]$l).Substring(0,[math]::Min(220,([string]$l).Length))) }
        $ok=($noticed -ge 0 -and $again -ge 0 -and $guard -ge 0 -and $c -ge 0 -and $d -gt $c -and $lock)
        if($ok){ $pass++ }else{ $fail++ }
        Say ('{0}: {1}: noticed {2}, running again {3}, turns afterwards {4} -> {5} in 20 s, stops noted {6}, guard on {7}, guard lock held {8}' -f $(if($ok){'PASS'}else{'FAIL'}),$name,($noticed -ge 0),($again -ge 0),$c,$d,$stops,($guard -ge 0),$lock)
        Stop-All
    }
}
Say ('RESULT: {0} passed, {1} failed, {2} not usable' -f $pass,$fail,$unusable)
if(Test-Path -LiteralPath $logFile){ Copy-Item -LiteralPath $logFile -Destination (Join-Path $Out 'YUMRAM.log') -Force }
if($fail -or $unusable){ exit 1 }
exit 0
