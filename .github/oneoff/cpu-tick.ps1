#requires -Version 5.1
# One-off, never merged, GitHub's machines only: which step of a CPU care check takes seconds under full load?
# The same setup as part 3 of Tests\CpuCareGamesTest.ps1. Each round is a new PowerShell, because the first time matters.
# A copy of Invoke-YumCpuBalanceTick notes the time at every statement; nothing else in it is changed.
param([switch]$Round,[int]$Number=0)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if(-not $env:GITHUB_ACTIONS){ throw 'Only on GitHub.' }
if(-not $Round){
    'Processors: {0}; {1}' -f [Environment]::ProcessorCount,(Get-CimInstance Win32_OperatingSystem).Caption
    foreach($n in 1..22){ & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Round -Number $n }
    exit 0
}
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
$script:Yum.Config.Logging=$false
$tmp=Join-Path $env:TEMP ('yum-tick-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$script:Yum.ConfigDirectory=$tmp; $script:Yum.ConfigFile=(Join-Path $tmp 'config.json')
Add-Type -TypeDefinition 'using System.Collections.Generic;using System.Diagnostics;public static class YumMark{public static List<int> L=new List<int>();public static List<double> T=new List<double>();static Stopwatch w=Stopwatch.StartNew();public static void At(int n){L.Add(n);T.Add(w.Elapsed.TotalMilliseconds);}public static void Clear(){L.Clear();T.Clear();}}'
$file=Join-Path $root 'Core\CpuBalance.ps1'
$t=$null;$e=$null; $ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$t,[ref]$e)
$fn=$ast.Find({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Invoke-YumCpuBalanceTick'},$true)
$places=@{}
foreach($b in $fn.Body.FindAll({param($a) $a -is [Management.Automation.Language.StatementBlockAst] -or $a -is [Management.Automation.Language.NamedBlockAst]},$true)){
    $up=$b.Parent; $inner=$false; while($null -ne $up -and $up -ne $fn){ if($up -is [Management.Automation.Language.ScriptBlockExpressionAst]){ $inner=$true }; $up=$up.Parent }
    if($inner){ continue }
    foreach($s in $b.Statements){ $places[$s.Extent.StartOffset]=$s.Extent.StartLineNumber }
}
$text=$fn.Extent.Text; $from=$fn.Extent.StartOffset
foreach($at in ($places.Keys | Sort-Object -Descending)){ $text=$text.Insert($at-$from,('[YumMark]::At({0});' -f $places[$at])) }
. ([scriptblock]::Create($text))
$src=Join-Path $tmp 'hog.cs'
Set-Content -LiteralPath $src -Encoding ASCII -Value 'using System;using System.Threading;static class H{static void Main(){int n=Environment.ProcessorCount*2;for(int t=0;t<n;t++){new Thread(()=>{long x=0;var sw=System.Diagnostics.Stopwatch.StartNew();while(sw.Elapsed.TotalSeconds<180){x++;}GC.KeepAlive(x);}).Start();}}}'
& (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe') /nologo /out:"$(Join-Path $tmp 'hog.exe')" $src | Out-Null
$lines=[IO.File]::ReadAllLines($file)
$game=Start-Process ping.exe -ArgumentList '-n','60','127.0.0.1' -WindowStyle Hidden -PassThru
$hog=Start-Process (Join-Path $tmp 'hog.exe') -WindowStyle Hidden -PassThru
try{
    (Get-Process -Id $hog.Id).PriorityClass=[Diagnostics.ProcessPriorityClass]::Normal
    try{ [Threading.Thread]::CurrentThread.Priority=[Threading.ThreadPriority]::AboveNormal }catch{}
    $script:Yum.Config['CpuBalanceEnabled']=$true;$script:Yum.Config['CpuCareLevel']='Balanced';$script:Yum.Config['CpuCareStrongOnBattery']=$false;$script:Yum.Config['CpuBalanceProcessPercent']=50
    $script:Yum['CpuCareForegroundOverride']=$game.Id;$script:Yum['CpuCareGameOverride']=$game.Id
    $null=Get-YumCpuProfile; $null=Get-YumCpuCareLevel; $null=Get-YumCpuBalanceSettings; $null=[YumProcTree]::Snapshot(); $null=Get-YumForegroundProcessId
    $me=[Diagnostics.Process]::GetCurrentProcess(); $all=@(); $slow=@()
    for($i=1;$i -le 9;$i++){
        [YumMark]::Clear(); $me.Refresh(); $cpu=$me.TotalProcessorTime.TotalMilliseconds; $gc=[GC]::CollectionCount(0); $sw=[Diagnostics.Stopwatch]::StartNew()
        Invoke-YumCpuBalanceTick
        $wall=$sw.Elapsed.TotalMilliseconds; [YumMark]::At(0); $me.Refresh(); $own=$me.TotalProcessorTime.TotalMilliseconds-$cpu; $all+=$wall
        if($wall -gt 1000){
            $gaps=for($k=1;$k -lt [YumMark]::T.Count;$k++){ [pscustomobject]@{Ms=[YumMark]::T[$k]-[YumMark]::T[$k-1];Line=[YumMark]::L[$k-1]} }
            $slow+=('  check {0}: {1:N0} ms, own CPU {2:N0} ms, clean-ups {3}, own part before the leak watch {4:N0} ms' -f $i,$wall,$own,([GC]::CollectionCount(0)-$gc),[double](Get-YumCpuBalanceState).TickMs)
            foreach($g in ($gaps | Sort-Object Ms -Descending | Select-Object -First 4)){ $slow+=('    {0,7:N0} ms  line {1}: {2}' -f $g.Ms,$g.Line,$lines[$g.Line-1].Trim().Substring(0,[math]::Min(110,$lines[$g.Line-1].Trim().Length))) }
        }
        Start-Sleep -Milliseconds ([math]::Max(50,1000-[int]$sw.Elapsed.TotalMilliseconds))
    }
    $r=(Get-YumCpuBalanceState).Restrained; 'round {0,2}: {1}; held back: {2}' -f $Number,(($all | ForEach-Object { '{0:N0}' -f $_ }) -join ' '),$r.ContainsKey($hog.Id)
    $slow
}finally{
    try{ Restore-YumCpuBalanceAll -Why 'test' }catch{}
    foreach($p in $hog,$game){ try{ $p.Kill() }catch{} }
    Start-Sleep -Milliseconds 300; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
