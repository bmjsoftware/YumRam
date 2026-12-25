#requires -Version 5.1
# 5.15 game CPU work: one-call process snapshot, fast and strict-mode-safe CPU care checks, and the learned
# (benchmark-based) level while gaming. Uses only a test hog and a test "game" (ping), never real programs.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')      # sets Set-StrictMode -Version Latest, like the app
Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
$tmp=Join-Path $env:TEMP ('yum-games-'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
$script:Yum.ConfigDirectory=$tmp;$script:Yum.ConfigFile=(Join-Path $tmp 'config.json')

# 1. Decision rule.
$kn=[pscustomobject]@{Knowledge=@(
    [pscustomobject]@{GameClass='Medium';Hog='Saturating';Low1ByLevel=[pscustomobject]@{Off=3;Gentle=8;Balanced=18;Strong=102}}
    [pscustomobject]@{GameClass='Medium';Hog='Bursty';Low1ByLevel=[pscustomobject]@{Off=6;Gentle=8;Balanced=14;Strong=11}}
    [pscustomobject]@{GameClass='Heavy';Hog='Saturating';Low1ByLevel=[pscustomobject]@{Off=3;Gentle=7;Balanced=22.1;Strong=22.5}}
    [pscustomobject]@{GameClass='Light';Hog='Saturating';Low1ByLevel=[pscustomobject]@{Off=90;Gentle=20;Balanced=21;Strong=20}})}
$a=Get-YumGamingAdvice -Knowledge $kn -CurrentLevel 'Balanced' -GameAloneShare 45 -OtherShare 70
Assert-That ($null -ne $a -and $a.Level -eq 'Strong') 'Medium game + heavy load: Strong was clearly better -> Strong.'
Assert-That ($null -eq (Get-YumGamingAdvice -Knowledge $kn -CurrentLevel 'Balanced' -GameAloneShare 50 -OtherShare 30)) 'Medium game + partial load: Balanced already best (falls back to Bursty data) -> no change.'
Assert-That ($null -eq (Get-YumGamingAdvice -Knowledge $kn -CurrentLevel 'Balanced' -GameAloneShare 70 -OtherShare 70)) 'Heavy: Strong only 2 % better -> under the 5 % margin, no change.'
Assert-That ($null -eq (Get-YumGamingAdvice -Knowledge $kn -CurrentLevel 'Gentle' -GameAloneShare 10 -OtherShare 70) -or (Get-YumGamingAdvice -Knowledge $kn -CurrentLevel 'Gentle' -GameAloneShare 10 -OtherShare 70).Level -ne 'Off') 'Never Off, even when Off measured best.'
Assert-That ($null -eq (Get-YumGamingAdvice -Knowledge $null -CurrentLevel 'Balanced' -GameAloneShare 40 -OtherShare 70)) 'No knowledge file -> no change.'
Assert-That ($null -eq (Get-YumGamingAdvice -Knowledge ([pscustomobject]@{Knowledge=@([pscustomobject]@{GameClass='Medium';Hog='Saturating'})}) -CurrentLevel 'Balanced' -GameAloneShare 40 -OtherShare 70)) 'Old knowledge without per-level results -> no change.'
$g=Get-YumGamingAdvice -Knowledge $kn -CurrentLevel 'Balanced' -GameAloneShare 0 -OtherShare 70
Assert-That ($null -ne $g -and $g.Level -eq 'Strong') 'Unknown game size: uses all heavy-load results (mean says Strong).'

# 2. One-call snapshot matches .NET for this process.
$snap=[YumProcTree]::Snapshot()
Assert-That ($null -ne $snap -and $snap.Count -gt 20) 'Snapshot lists processes.'
$me=Get-Process -Id $PID
Assert-That ([math]::Abs($snap[$PID].CpuMs - $me.TotalProcessorTime.TotalMilliseconds) -lt 1500) 'CPU time matches .NET.'
Assert-That ($snap[$PID].Session -eq $me.SessionId) 'Session matches.'
Assert-That ([datetime]::FromFileTime($snap[$PID].CreateTime).ToString('s') -eq $me.StartTime.ToString('s')) 'Start time matches.'
$sw=[Diagnostics.Stopwatch]::StartNew(); 1..10 | ForEach-Object { $null=[YumProcTree]::Snapshot() }
Assert-That (($sw.Elapsed.TotalMilliseconds/10) -lt 60) ('Snapshot should take a few ms, took {0:N0} ms.' -f ($sw.Elapsed.TotalMilliseconds/10))

# 2b. An idle PC must read as idle (regression found from a screenshot: the snapshot includes the System Idle
#     Process, PID 0, whose CPU time is idle time - counted, the PC always looked ~100 % busy).
$script:Yum['CpuBalance']=$null;$script:Yum.Config['CpuBalanceEnabled']=$true
Invoke-YumCpuBalanceTick; Start-Sleep -Milliseconds 1000; Invoke-YumCpuBalanceTick
$idlePct=[double](Get-YumCpuBalanceState).SystemPercent
$real=[double](Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 1).CounterSamples[0].CookedValue
Assert-That ($idlePct -lt [math]::Max(60,$real+40)) ('CPU care thinks the PC is at {0:N0} % while Windows says {1:N0} %.' -f $idlePct,$real)
Assert-That (-not (Get-YumCpuBalanceState)['Usage'].ContainsKey(0)) 'The System Idle Process is never counted.'
$script:Yum['CpuBalance']=$null

# 3. Real checks in a user session against a test hog: services are intentionally protected.
$currentSessionId=[int](Get-Process -Id $PID).SessionId
$cpuIntegrationSummary='interactive user-session process-priority integration exercised'
if($currentSessionId -eq 0){
    $policySettings=Get-YumCpuBalanceSettings
    $candidate=[pscustomobject]@{Name='yum-test-hog';Id=2147483000;SessionId=1;Priority='Normal';Path=''}
    $serviceCandidate=[pscustomobject]@{Name='yum-test-hog';Id=2147483001;SessionId=0;Priority='Normal';Path=''}
    Assert-That ((Test-YumCpuBalanceEligible -P $serviceCandidate -ForegroundPid 0 -ForegroundName '' -GamePid 0 -Settings $policySettings) -eq 'service') 'Session 0 service processes remain protected.'
    Assert-That ((Test-YumCpuBalanceEligible -P $candidate -ForegroundPid 0 -ForegroundName '' -GamePid 0 -Settings $policySettings) -eq '') 'An ordinary user-session process is eligible for CPU care.'
    $cpuIntegrationSummary='session-0 policy checks only; live process-priority integration skipped'
}else{
    # 3. Real checks in strict mode against a test hog: it is held back, room is made for the "game", no errors.
    $src=Join-Path $tmp 'hog.cs'
    Set-Content -LiteralPath $src -Encoding ASCII -Value 'using System;using System.Threading;static class H{static void Main(){int n=Environment.ProcessorCount*2;for(int t=0;t<n;t++){new Thread(()=>{long x=0;var sw=System.Diagnostics.Stopwatch.StartNew();while(sw.Elapsed.TotalSeconds<180){x++;}GC.KeepAlive(x);}).Start();}}}'
    & (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe') /nologo /out:"$(Join-Path $tmp 'hog.exe')" $src | Out-Null
    $game=Start-Process ping.exe -ArgumentList '-n','40','127.0.0.1' -WindowStyle Hidden -PassThru
    $hog=Start-Process (Join-Path $tmp 'hog.exe') -WindowStyle Hidden -PassThru
    try{
        # Some hosted runners launch child processes below Normal. The test hog is synthetic, so normalize
        # its starting priority before measurement and verify CPU care itself makes the later change.
        $hogInitial=Get-Process -Id $hog.Id -ErrorAction Stop
        $hogInitial.PriorityClass=[System.Diagnostics.ProcessPriorityClass]::Normal
        Assert-That ([string]$hogInitial.PriorityClass -eq 'Normal') 'The synthetic test hog starts at Normal priority.'
        $hogStartSession=[int]$hogInitial.SessionId
        $hogStartReason=Test-YumCpuBalanceEligible -P ([pscustomobject]@{Name='hog';Id=$hog.Id;SessionId=$hogStartSession;Priority=[string]$hogInitial.PriorityClass;Path=(Join-Path $tmp 'hog.exe')}) -ForegroundPid $game.Id -ForegroundName 'ping' -GamePid $game.Id -Settings (Get-YumCpuBalanceSettings)
        Assert-That (-not $hogStartReason) ("The synthetic test hog must be eligible before CPU care starts. Reason: {0}" -f $hogStartReason)
        try{ [System.Threading.Thread]::CurrentThread.Priority=[System.Threading.ThreadPriority]::AboveNormal }catch{}
        $script:Yum.Config['CpuBalanceEnabled']=$true;$script:Yum.Config['CpuCareLevel']='Balanced';$script:Yum.Config['CpuCareStrongOnBattery']=$false
        # Keep the normal restraint cap and raise only the test threshold so unrelated runner workloads are not changed.
        # 50, not 90 (main run 49168410122, 2026-12-13): on a shared runner the hog got 86.4 % of the PC, never reached 90 %
        # for 2 ticks in a row and so was never held back - the test, not CPU care (its real threshold is 10 %).
        $script:Yum.Config['CpuBalanceProcessPercent']=50
        $script:Yum['CpuCareForegroundOverride']=$game.Id;$script:Yum['CpuCareGameOverride']=$game.Id
        # 5.28.9 (CI run 49249567418, 5,908 ms): warm up like the worker does before its first tick - the one-time WMI
        # CPU-layout lookup (Get-YumCpuProfile, cached afterwards) used to land inside a timed tick. Not a product problem.
        $null=Get-YumCpuProfile; $null=Get-YumCpuCareLevel; $null=Get-YumCpuBalanceSettings; $null=[YumProcTree]::Snapshot(); $null=Get-YumForegroundProcessId
        $ms=@()
        $own=@(); for($i=0;$i -lt 7;$i++){ $me.Refresh(); $cpu0=$me.TotalProcessorTime; $sw=[Diagnostics.Stopwatch]::StartNew(); Invoke-YumCpuBalanceTick; $ms+=$sw.Elapsed.TotalMilliseconds; $me.Refresh(); $own+=($me.TotalProcessorTime-$cpu0).TotalMilliseconds; Start-Sleep -Milliseconds ([math]::Max(50,1000-[int]$sw.Elapsed.TotalMilliseconds)) }
        $st=Get-YumCpuBalanceState
        $hogProcess=Get-Process -Id $hog.Id -ErrorAction Stop
        $hogSessionId=[int]$hogProcess.SessionId
        $hogPriority=[string]$hogProcess.PriorityClass
        $usageMap=$st['Usage']
        $hogUse=if($null -ne $usageMap -and $usageMap.ContainsKey($hog.Id)){[double]$usageMap[$hog.Id]}else{-1.0}
        $hotMap=$st['Hot']
        $hogHot=if($null -ne $hotMap -and $hotMap.ContainsKey($hog.Id)){[int]$hotMap[$hog.Id]}else{0}
        $alreadyRestrained=@($st.Restrained.Values | ForEach-Object { '{0}:{1}' -f $_.Name,$_.Id })
        Assert-That ($st.Restrained.ContainsKey($hog.Id)) ("The test hog is held back (usage {5:N1}% of the PC, {7:N1}% in all; test threshold 50%). Runner session={0}, hog session={1}, starting session={2}, starting eligible reason='{3}', final priority={4}, measured usage={5:N1}%, hot ticks={6}, system load={7:N1}%, restrained={8}/{9} [{10}]." -f $currentSessionId,$hogSessionId,$hogStartSession,$hogStartReason,$hogPriority,$hogUse,$hogHot,[double]$st.SystemPercent,$st.Restrained.Count,(Get-YumCpuBalanceSettings).MaxRestrained,($alreadyRestrained -join ', '))
        Assert-That ($hogPriority -in 'BelowNormal','Idle') ("The test hog's actual process priority must be lowered, not just recorded. Actual: {0}" -f $hogPriority)
        $r=$st.Restrained[$hog.Id]
        Assert-That ([string]$r.AppliedPriority -eq $hogPriority) ("Recorded priority must match Windows process priority. Recorded: {0}; actual: {1}" -f $r.AppliedPriority,$hogPriority)
        $prof=Get-YumCpuProfile
        if([uint64]$prof.HogMask -ne 0){ Assert-That ([bool]$r.Room -and [uint64]$r.RoomMask -ne 0) 'Room is made for the game (no strict-mode error on the record).' }
        # Judged by the median of the last 3 ticks, with a hard cap on the worst, so one slow runner moment does not fail
        # the run but a real slowdown still does.
        $last=@($ms | Select-Object -Last 3 | Sort-Object); $median=[double]$last[1]; $worst=[double]$last[2]
        Assert-That ($median -lt 600 -and $worst -lt 2000) ('Checks took {2} ms; their own CPU time {3} ms. Under full load they should be well under 1 s: median of the last 3 {0:N0} ms (limit 600), worst {1:N0} ms (limit 2,000).' -f $median,$worst,(($ms | ForEach-Object { '{0:0}' -f $_ }) -join ' '),(($own | ForEach-Object { '{0:0}' -f $_ }) -join ' '))   # the times first: the list of results keeps only 160 characters
    }finally{
        try{ Restore-YumCpuBalanceAll -Why 'test' }catch{}
        foreach($p in $hog,$game){ try{$p.Kill()}catch{} }
        $script:Yum['CpuCareForegroundOverride']=0;$script:Yum['CpuCareGameOverride']=0
        Start-Sleep -Milliseconds 300
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    
}
# 3b. While gaming the PC counts as busy from 50 % (focused re-test: starved game at 50-55 % whole-PC load).
$cbx=[IO.File]::ReadAllText((Join-Path $root 'Core\CpuBalance.ps1'))
Assert-That ($cbx.Contains('$busyAt=Get-YumCpuBusyAt -SystemPercent ([double]$cfg.SystemPercent) -Gaming ([bool]$gamingNow)') -and $cbx -match 'if\(\$total -ge \$busyAt\)' -and (Get-YumCpuBusyAt -SystemPercent 70 -Gaming $true) -eq 50 -and (Get-YumCpuBusyAt -SystemPercent 40 -Gaming $true) -eq 40 -and (Get-YumCpuBusyAt -SystemPercent 70 -Gaming $false) -eq 70) 'Gaming lowers the busy trigger to 50 %.'

# 4. Wiring.
$cb=[IO.File]::ReadAllText((Join-Path $root 'Core\CpuBalance.ps1'))
Assert-That ($cb -notmatch 'Get-CimInstance Win32_Process\b') 'No per-program WMI query in CPU care any more.'
Assert-That ($cb -match 'warm up while the PC is') 'The worker warms up at start.'
Assert-That ($cb -match '\$strong=\(\$effLevel -eq ''Strong''\)') 'Holding back uses the effective (learned) level.'
Write-Host ('CpuCareGamesTest passed. Runner session {0}; {1}.' -f $currentSessionId,$cpuIntegrationSummary)
