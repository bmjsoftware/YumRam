#requires -Version 5.1
# One-off (Engineering, 2026-12-22, asked for by QA), GitHub's machines only: can the pause of Q-021 (issue 131) also begin
# LATER, minutes after the start, and not only right after it?
# MADE ON PURPOSE: the test moves the pointer onto and off YUMRAM's buttons that have a help text. Nothing else is forced:
# no timer is added, nothing is made busy. YUMRAM's own timers are read inside its process while each help text is open.
#   PASS        no pause in all hovers, and help texts really opened
#   FAIL        at least one pause
#   NOT USABLE  the window or its timers could not be read, the pause was there before the first hover, or no help text opened
# A pause = the window's 4-times-a-second timer had no turn for 1.5 s or more, and still none 10 s later with the pointer left alone.
param([Parameter(Mandatory=$true)][string]$Zip,[Parameter(Mandatory=$true)][string]$Row,[Parameter(Mandatory=$true)][string]$Out,[int]$FromMinute=3,[int]$ToMinute=10,[int]$MinHovers=60)
$ErrorActionPreference='Stop'
if([string]$env:GITHUB_ACTIONS -ne 'true'){ throw 'This runs only on a GitHub Actions machine, never on a PC.' }
[void](New-Item -ItemType Directory -Path $Out -Force)
$report=Join-Path $Out 'report.txt'
function Say([string]$Text){ $line='[{0}] {1} | {2}' -f (Get-Date -Format 'HH:mm:ss'),$Row,$Text; Write-Host $line; Add-Content -LiteralPath $report -Value $line -Encoding UTF8 }
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type -Namespace Lp -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f,int dx,int dy,uint d,System.IntPtr e); [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);'
function Move-Pointer([int]$X,[int]$Y){ [void][Lp.U]::SetCursorPos($X,$Y); Start-Sleep -Milliseconds 100; [Lp.U]::mouse_event(1,1,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 100; [Lp.U]::mouse_event(1,-1,0,0,[IntPtr]::Zero) }
function Move-Away { Move-Pointer 2 ([Lp.U]::GetSystemMetrics(1)-2) }

# Runs inside YUMRAM, on a runspace of its own; only reads.
$inside={
    $any=[Reflection.BindingFlags]'Instance,Static,Public,NonPublic'
    $yum=[AppDomain]::CurrentDomain.GetData('late-pause-yum')
    if($null -eq $yum){
        $r1=Get-Runspace -Id 1
        $ec=$null; foreach($n in 'ExecutionContext','GetExecutionContext'){ if($null -eq $ec){ $pr=$r1.GetType().GetProperty($n,$any); if($pr){ $ec=$pr.GetValue($r1,$null) } } }
        $ss=$ec.GetType().GetProperty('EngineSessionState',$any).GetValue($ec,$null)
        foreach($scopeName in 'CurrentScope','ScriptScope','GlobalScope'){
            $sc=$ss.GetType().GetProperty($scopeName,$any).GetValue($ss,$null)
            while($null -ne $sc -and $null -eq $yum){
                $vars=$sc.GetType().GetProperty('Variables',$any).GetValue($sc,$null); if($vars.ContainsKey('Yum')){ $yum=$vars['Yum'].Value }
                $sc=$sc.GetType().GetProperty('Parent',$any).GetValue($sc,$null)
            }
        }
        if($null -eq $yum){ 'settings table not found'; return }
        [AppDomain]::CurrentDomain.SetData('late-pause-yum',$yum)
    }
    $probe=$yum['UiLagProbe']; $timer=$yum['UiTimer']
    if($null -eq $probe -or $null -eq $timer){ 'timers not there yet'; return }
    $disp=$timer.Dispatcher
    $list=$disp.GetType().GetField('_timers',$any).GetValue($disp).ToArray()
    $now=[Environment]::TickCount; $long=0; $hour=0; $overdue=0; $worst=0; $own='not in the list'
    foreach($t in $list){
        if($null -eq $t){ continue }
        $wait=[int]$t.GetType().GetField('_dueTimeInTicks',$any).GetValue($t)-$now
        if($t.Interval.TotalDays -gt 20){ $long++; continue }
        if($t.Interval.TotalMinutes -eq 60){ $hour++ }
        if($wait -lt 0){ $overdue++; if($wait -lt $worst){ $worst=$wait } }
        if([object]::ReferenceEquals($t,$timer)){ $own=[string]$wait }
    }
    'still={0} long={1} hour={2} overdue={3} worst={4} timers={5} window timer due in={6}' -f ($probe.Clock.ElapsedMilliseconds-$probe.Last),$long,$hour,$overdue,$worst,$list.Count,$own
}
$script:rs=$null
function Read-Inside([int]$ProcessId){
    $why=''
    foreach($try in 1..3){
        $ps=$null
        try{
            if($null -eq $script:rs -or [string]$script:rs.RunspaceStateInfo.State -ne 'Opened'){
                $ci=New-Object System.Management.Automation.Runspaces.NamedPipeConnectionInfo -ArgumentList $ProcessId
                $ci.OpenTimeout=15000; $script:rs=[runspacefactory]::CreateRunspace($ci); $script:rs.Open()
            }
            $ps=[powershell]::Create(); $ps.Runspace=$script:rs; [void]$ps.AddScript($inside.ToString())
            $h=$ps.BeginInvoke(); if(-not $h.AsyncWaitHandle.WaitOne(20000)){ throw 'no answer in 20 s' }
            $said=(@($ps.EndInvoke($h) | ForEach-Object { [string]$_ }) -join '; '); $why=$said
            if($ps.Streams.Error.Count){ $why='error: '+[string]$ps.Streams.Error[0] }
            if($said -match '^still=(\d+) long=(\d+) hour=(\d+) overdue=(\d+)'){ return [pscustomobject]@{Ok=$true;Still=[long]$Matches[1];Long=[int]$Matches[2];Hour=[int]$Matches[3];Overdue=[int]$Matches[4];Text=$said} }
        }catch{ $why=$_.Exception.Message; try{ $script:rs.Dispose() }catch{}; $script:rs=$null }
        finally{ if($ps){ try{ $ps.Dispose() }catch{} } }
        Start-Sleep 1
    }
    return [pscustomobject]@{Ok=$false;Still=-1L;Long=0;Hour=0;Overdue=0;Text=('not readable: '+$why)}
}

$dir=Join-Path $Out 'app'
Expand-Archive -LiteralPath $Zip -DestinationPath $dir -Force
$exe=@(Get-ChildItem -LiteralPath $dir -Recurse -Filter 'YUMRAM.exe' | Select-Object -First 1)[0]
$root=$exe.DirectoryName
$cfg=[ordered]@{ElevationMode='Never';UpdateCheckEnabled=$false;CommunityEndpoint5287=$true;CommunityOneSwitch5289=$true;CommunityShareResults=$false;CommunityShareAsked=$true}
[IO.File]::WriteAllText((Join-Path $root 'config.json'),($cfg | ConvertTo-Json),(New-Object Text.UTF8Encoding $false))
function Get-Ours { @(Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -like "*$root*" -or [string]$_.ExecutablePath -like "$root*" }) }
function Stop-Now([string]$Text,[int]$Code){
    Say $Text
    if($script:rs){ try{ $script:rs.Dispose() }catch{} }
    Move-Away; foreach($x in @(Get-Ours)){ try{ Stop-Process -Id $x.ProcessId -Force }catch{} }; Start-Sleep 3
    $l=Join-Path $root 'YUMRAM.log'; if(Test-Path -LiteralPath $l){ Copy-Item -LiteralPath $l -Destination (Join-Path $Out 'YUMRAM.log') -Force }
    exit $Code
}

Say ('machine {0}; MADE ON PURPOSE: the test moves the pointer' -f [Environment]::OSVersion.Version)
Move-Away   # no help text during the start itself
Start-Process -FilePath $exe.FullName -WorkingDirectory $root | Out-Null
$sw=[Diagnostics.Stopwatch]::StartNew(); $app=0
while($app -eq 0 -and $sw.Elapsed.TotalSeconds -lt 60){ Start-Sleep 1; $a=@(Get-Ours | Where-Object { $_.Name -eq 'powershell.exe' -and [string]$_.CommandLine -like '*YUMRAM.ps1*' }); if($a.Count){ $app=[int]$a[0].ProcessId } }
if($app -eq 0){ Stop-Now 'RESULT: NOT USABLE: YUMRAM did not start' 1 }
while($sw.Elapsed.TotalMinutes -lt ($FromMinute-0.5)){ Start-Sleep 5 }

# The buttons and texts with a help text, read once: their places don't change while no page is opened.
$win=$null
foreach($w in @([Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition))){ try{ if($w.Current.ProcessId -eq $app -and [string]$w.Current.Name -match 'YUMRAM'){ $win=$w; break } }catch{} }
if($null -eq $win){ Stop-Now 'RESULT: NOT USABLE: no YUMRAM window on the screen' 1 }
try{ [void][Lp.U]::SetForegroundWindow([IntPtr]$win.Current.NativeWindowHandle) }catch{}
$places=@(); $frame=$win.Current.BoundingRectangle
foreach($e in @($win.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition))){
    try{
        $c=$e.Current; $b=$c.BoundingRectangle
        if([string]$c.HelpText -and -not $c.IsOffscreen -and $b.Width -gt 8 -and $b.Height -gt 8 -and $frame.Contains($b)){ $places+=[pscustomobject]@{Name=$(if($c.AutomationId){[string]$c.AutomationId}else{[string]$c.Name});X=[int]($b.X+[math]::Min(20,$b.Width/2));Y=[int]($b.Y+$b.Height/2)} }
    }catch{}
}
if($places.Count -lt 5){ Stop-Now ('RESULT: NOT USABLE: only {0} places with a help text found' -f $places.Count) 1 }
Say ('{0} places with a help text: {1}' -f $places.Count,((@($places | ForEach-Object Name) | Select-Object -First 40) -join ', '))
while($sw.Elapsed.TotalMinutes -lt $FromMinute){ Start-Sleep 1 }
$r=Read-Inside $app
Say ('before the first hover, {0:N1} min after the start: {1}' -f $sw.Elapsed.TotalMinutes,$r.Text)
if(-not $r.Ok){ Stop-Now 'RESULT: NOT USABLE: the timers could not be read' 1 }
if($r.Still -ge 1500){ Stop-Now 'RESULT: NOT USABLE: the timers already stood still before the first hover' 1 }

$hovers=0; $opened=0; $unread=0; $behind=0; $pauses=0; $ended=0; $order=@($places | Sort-Object { Get-Random })
while($sw.Elapsed.TotalMinutes -lt $ToMinute -or ($hovers -lt $MinHovers -and $sw.Elapsed.TotalMinutes -lt ($ToMinute+5))){
    $p=$order[$hovers % $order.Count]; $hovers++; $at=$sw.Elapsed.TotalMinutes
    Move-Pointer $p.X $p.Y; Start-Sleep -Milliseconds 2800
    $r=Read-Inside $app
    if(-not $r.Ok){ $unread++; Say ('hover {0} ({1}): {2}' -f $hovers,$p.Name,$r.Text); Move-Away; if(-not (Get-Process -Id $app -ErrorAction SilentlyContinue)){ Stop-Now 'RESULT: NOT USABLE: YUMRAM is gone' 1 }; continue }
    if($r.Long -or $r.Hour){ $opened++ }
    if($r.Overdue){ $behind++ }
    if($r.Still -ge 1500){
        Say ('hover {0} ({1}), {2:N1} min after the start: {3}' -f $hovers,$p.Name,$at,$r.Text)
        Start-Sleep 10; $r2=Read-Inside $app; Say ('   10 s later, pointer left alone: {0}' -f $r2.Text)
        $real=($r2.Ok -and $r2.Still -ge 10000); if($real){ $pauses++ }
        Move-Away; $m=[Diagnostics.Stopwatch]::StartNew(); $back=$false
        while(-not $back -and $m.Elapsed.TotalSeconds -lt 15){ Start-Sleep 1; $r3=Read-Inside $app; $back=($r3.Ok -and $r3.Still -lt 1000) }
        Say ('   {0}; pointer moved away: {1} after {2:N0} s: {3}' -f $(if($real){'PAUSE'}else{'no pause, only a slow moment'}),$(if($back){'the timers go on'}else{'STILL STANDING'}),$m.Elapsed.TotalSeconds,$r3.Text)
        if($real -and $back){ $ended++ }
        if(-not $back){ Say '   stopped here: the timers did not come back'; break }
    }else{ Move-Away; Start-Sleep -Milliseconds 500 }
}
$sum='{0} hovers from minute {1} to {2:N1}; help text''s timer seen open in {3}; not readable {4}; another timer overdue at the reading in {5}; pauses {6}, of these ended when the pointer moved away {7}' -f $hovers,$FromMinute,$sw.Elapsed.TotalMinutes,$opened,$unread,$behind,$pauses,$ended
if($pauses){ Stop-Now ('RESULT: FAIL: '+$sum) 1 }
if($opened -lt [int]($hovers/2) -or $hovers -lt $MinHovers -or $unread -gt [int]($hovers/10)){ Stop-Now ('RESULT: NOT USABLE: '+$sum) 1 }
Stop-Now ('RESULT: PASS: '+$sum) 0
