#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (D-041 note 18): CPU care gives a program back when you switch to it, and leaves it alone while it is in front.
#  1. The decision itself: right after a switch and at the next full look, with the other held-back program left as it is.
#  2. The real thing: YUMRAM's own worker, real windows, a real switch, and how long it takes.
# Two made-up busy programs with a small window keep the whole PC busy, so this runs on GitHub's test machines only.
# Time limit: 300 s
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true'){ Write-Host 'CpuCareSwitchTest skipped: it keeps the whole PC busy, so it runs on GitHub''s test machines only.'; return }
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1'); Initialize-YumConfig
Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace YumTest -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern void keybd_event(byte k,byte s,uint f,UIntPtr x);'
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
if([int](Get-Process -Id $PID).SessionId -eq 0){ throw 'NO RESULT: this machine runs the test without a desktop.' }
$tmp=Join-Path $env:TEMP ('yum-switch-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
[IO.File]::WriteAllText("$tmp\w.cs",@'
using System; using System.Drawing; using System.Threading; using System.Windows.Forms;
static class W { [STAThread] static void Main(string[] a) {
    int n = int.Parse(a[0]), x = int.Parse(a[1]);
    new Thread(() => { Thread.Sleep(290000); Environment.Exit(0); }) { IsBackground = true, Priority = ThreadPriority.Highest }.Start();   // never left behind when the test itself is stopped
    for (int i = 0; i < n; i++) new Thread(() => { long v = 0; while (true) v++; }) { IsBackground = true }.Start();
    Application.Run(new Form { Text = "CPU care test " + x, StartPosition = FormStartPosition.Manual, Location = new Point(x, 60), Size = new Size(260, 160) });
} }
'@)
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
foreach($n in 'yumbusy1','yumbusy2','yumfront'){ & $csc /nologo /target:winexe "/out:$tmp\$n.exe" /reference:System.Windows.Forms.dll /reference:System.Drawing.dll "$tmp\w.cs" | Out-Null; Assert-That (Test-Path -LiteralPath "$tmp\$n.exe") "$n was built." }
$cores=[Environment]::ProcessorCount; $procs=@(); $clock=[Diagnostics.Stopwatch]::StartNew()
# Every step says when it was reached, and the test ends by itself before it is cut off: it then says which step took so long.
$at={ param([string]$Step) Write-Host ('{0:N0} s: {1}' -f $clock.Elapsed.TotalSeconds,$Step); if($clock.Elapsed.TotalSeconds -gt 240){ throw ('NO RESULT: this machine was too slow, 240 s are over at "{0}".' -f $Step) } }
$prio={ param($P) $P.Refresh(); [string]$P.PriorityClass }
$held={ param($P) (Get-YumCpuBalanceState).Restrained.ContainsKey($P.Id) -and (& $prio $P) -in 'BelowNormal','Idle' }
try{
    $a=Start-Process "$tmp\yumbusy1.exe" -ArgumentList $cores,'40' -PassThru; $b=Start-Process "$tmp\yumbusy2.exe" -ArgumentList $cores,'340' -PassThru
    $front=Start-Process "$tmp\yumfront.exe" -ArgumentList '0','640' -PassThru; $procs=@($a,$b,$front)
    foreach($p in $procs){ [void]$p.WaitForInputIdle(20000); $p.PriorityClass='Normal' }   # some machines start programs lower
    $all=[int64]$a.ProcessorAffinity; & $at 'the busy programs run'
    $c=$script:Yum.Config; $c['CpuBalanceEnabled']=$true; $c['CpuCareLevel']='Balanced'; $c['CpuCareStrongOnBattery']=$false; $c['CpuBalanceProcessPercent']=20   # only the two busy ones reach this
    try{ [System.Threading.Thread]::CurrentThread.Priority='AboveNormal' }catch{}

    # ---- 1. the decision, with a made-up program in front
    $realFront=${function:Get-YumForegroundProcessId}; $script:fg=$front.Id; function Get-YumForegroundProcessId { return [int]$script:fg }
    $null=Get-YumCpuProfile; $null=[YumProcTree]::Snapshot()
    $hold={ param([string]$When) for($i=0;$i -lt 30 -and -not ((& $held $a) -and (& $held $b));$i++){ & $at ('{0}, look {1}' -f $When,($i+1)); Invoke-YumCpuBalanceTick; Start-Sleep -Milliseconds 1000 }
        Assert-That ((& $held $a) -and (& $held $b)) ('{0}: both busy programs are held back ({1}, {2}; the PC at {3:N0} %).' -f $When,(& $prio $a),(& $prio $b),(Get-YumCpuBalanceState).SystemPercent) }
    & $hold 'At the start'
    Invoke-YumCpuBalanceTick; (Get-YumCpuBalanceState).LastTick=[datetime]::UtcNow; $script:fg=$a.Id; Invoke-YumCpuBalanceTick   # as when Windows reports the switch
    Assert-That ((& $prio $a) -eq 'Normal' -and [int64]$a.ProcessorAffinity -eq $all -and -not (Get-YumCpuBalanceState).Restrained.ContainsKey($a.Id)) 'Switched to it: it has its priority and all its cores back at once.'
    Assert-That (& $held $b) 'The other busy program stays held back.'
    for($i=0;$i -lt 6;$i++){ Start-Sleep -Milliseconds 1000; Invoke-YumCpuBalanceTick; Assert-That ((& $prio $a) -eq 'Normal') "In front and busy: left alone (look $($i+1))." }
    $script:fg=$front.Id; & $hold 'Behind again'
    Start-Sleep -Milliseconds 1100; $script:fg=$a.Id; Invoke-YumCpuBalanceTick
    Assert-That ((& $prio $a) -eq 'Normal' -and [int64]$a.ProcessorAffinity -eq $all) 'When Windows didn''t report the switch, the next look gives it back.'
    Restore-YumCpuBalanceAll -Why 'test'; Assert-That ((& $prio $a) -eq 'Normal' -and (& $prio $b) -eq 'Normal') 'Everything is back.'
    ${function:Get-YumForegroundProcessId}=$realFront; $script:Yum['CpuBalance']=$null

    # ---- 2. YUMRAM's own worker, and a real switch between real windows
    $toFront={ param($P) $P.Refresh(); [YumTest.Win]::keybd_event(0x12,0,0,[UIntPtr]::Zero); [void][YumTest.Win]::SetForegroundWindow($P.MainWindowHandle); [YumTest.Win]::keybd_event(0x12,0,2,[UIntPtr]::Zero) }
    $isFront={ param($P) (Get-YumForegroundProcessId) -eq $P.Id }
    $switch={ param($P) for($i=0;$i -lt 20 -and -not (& $isFront $P);$i++){ & $toFront $P; [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }; if(-not (& $isFront $P)){ throw 'NO RESULT: this machine doesn''t let the test put a window in front.' } }
    Assert-That ([YumForegroundHook]::Start()) 'Windows reports switches to YUMRAM.'
    & $at 'the worker starts'; Start-YumCpuBalanceWorker; $took=@()
    foreach($round in 1..3){
        & $at "round $round"
        & $switch $front
        for($i=0;$i -lt 400 -and $clock.Elapsed.TotalSeconds -lt 240 -and -not ((& $held $a) -and (& $held $b));$i++){ [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
        Assert-That ((& $held $a) -and (& $held $b)) "Round ${round}: the worker holds both busy programs back."
        & $at "round ${round}: both held back"
        $sw=[Diagnostics.Stopwatch]::StartNew(); & $toFront $a
        while((& $prio $a) -ne 'Normal' -and $sw.ElapsedMilliseconds -lt 15000){ [System.Windows.Forms.Application]::DoEvents(); if($sw.ElapsedMilliseconds -gt 300 -and -not (& $isFront $a)){ & $toFront $a }; Start-Sleep -Milliseconds 5 }
        $ms=$sw.ElapsedMilliseconds; if(-not (& $isFront $a)){ throw 'NO RESULT: this machine doesn''t let the test put a window in front.' }
        Assert-That ((& $prio $a) -eq 'Normal' -and [int64]$a.ProcessorAffinity -eq $all) "Round ${round}: the program in front was given back (looked for $ms ms)."
        $took+=$ms; Assert-That (& $held $b) "Round ${round}: the other one stays held back."
        for($i=0;$i -lt 40;$i++){ [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100; Assert-That ((& $prio $a) -eq 'Normal') "Round ${round}: left alone while it is in front." }
    }
    Assert-That (($took | Measure-Object -Maximum).Maximum -le 5000) ('Given back within 5 seconds on a fully busy PC: {0} ms.' -f ($took -join ', '))
    Stop-YumCpuBalanceWorker; Assert-That ((& $prio $a) -eq 'Normal' -and (& $prio $b) -eq 'Normal') 'YUMRAM closes: both are back.'
}finally{
    try{ Stop-YumCpuBalanceWorker }catch{}; try{ Restore-YumCpuBalanceAll -Why 'test' }catch{}; try{ [YumForegroundHook]::Stop() }catch{}
    foreach($p in $procs){ try{ $p.Kill(); [void]$p.WaitForExit(5000) }catch{} }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ('CpuCareSwitchTest passed. After a switch the program was given back in {0} ms ({1} processors, whole PC busy).' -f ($took -join ', '),$cores)
