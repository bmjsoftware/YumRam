#requires -Version 5.1
<#
5.29.2 (#116): an automatic clean counts its gain with its decimals.

The bug: [math]::Max(0,$after-$before) gives a WHOLE number in Windows PowerShell 5.1 when the first value is a
whole-number literal and the second is worked out at run time. A gain of 0.13 GB became 0, and 0.7 GB became 1.
So every automatic clean (each in-game top-up included) reported its gain in whole GB, the controller read a real
0.2-0.4 GB gain as "no progress" and backed off, and "memory in use" moved in whole-GB steps.

This test checks:
  1. the gain helper keeps decimals;
  2. the live memory reading keeps decimals (used = total - available), in the app and in the telemetry worker's own
     copy, and the real clean-to-target function reports its gain and its distance to the goal with decimals;
  3. the controller does not back off after a real 0.3 GB gain, and does back off after no gain;
  4. no line in the app works out a GB value through [math]::Max/Min with a whole-number literal first.
#>
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App\Bootstrap.ps1')
Initialize-YumConfig
function Assert-That { param([bool]$Condition,[string]$Message) if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yumram-gain-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    $script:Yum.ConfigDirectory=$tmp
    $script:Yum.Config.Logging=$false

    # 1. The helper.
    $g=Get-YumGainGB -From 7.5 -To 7.63
    Assert-That ($g -is [double] -and [math]::Abs($g-0.13) -lt 0.0001) ("A 0.13 GB gain stays 0.13 (got {0})." -f $g)
    $g=Get-YumGainGB -From 7.5 -To 8.2
    Assert-That ([math]::Abs($g-0.7) -lt 0.0001) ("A 0.7 GB gain stays 0.7 (got {0})." -f $g)
    Assert-That ((Get-YumGainGB -From 8.0 -To 7.0) -eq 0) 'A loss counts as no gain, never below 0.'
    Assert-That ([math]::Abs((Get-YumGainGB -From 7.6 -To 8.0)-0.4) -lt 0.0001) 'The same helper gives the distance to a goal.'
    if($PSVersionTable.PSVersion.Major -eq 5){
        # The trap itself, so a later reader sees why the helper exists.
        $before=[double]7.5; $after=[double]7.63
        Assert-That (([math]::Max(0,$after-$before)) -eq 0) 'Windows PowerShell 5.1 still rounds [math]::Max(0,<run-time value>) to a whole number.'
    }

    # 2. The live reading.
    $m=Get-YumMemoryTelemetry
    Assert-That ($null -ne $m -and [double]$m.TotalGB -gt 0) 'The memory reading works.'
    Assert-That ([math]::Abs([double]$m.UsedGB-([double]$m.TotalGB-[double]$m.AvailableGB)) -lt 0.001) ("Memory in use is total minus available, with decimals (used {0}, total {1}, available {2})." -f $m.UsedGB,$m.TotalGB,$m.AvailableGB)
    Assert-That ([math]::Abs([double]$m.UsedPercent-(([double]$m.TotalGB-[double]$m.AvailableGB)/[double]$m.TotalGB*100)) -lt 0.01) 'The used share follows the true value.'

    # 2b. The telemetry worker has its own copy of the reading (it runs in its own runspace). QA: a text check does not
    # see a rounding written another way, so check what the worker's function returns, both ways it can read.
    $workerTokens=$null; $workerErrors=$null
    $workerAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Core\TelemetryWorker.ps1'),[ref]$workerTokens,[ref]$workerErrors)
    $workerFn=$workerAst.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-MemoryFast' },$true)
    Assert-That ($null -ne $workerFn) 'The telemetry worker has its memory reading (Get-MemoryFast).'
    $workerText=$workerFn.Extent.Text
    $nativeCheck='"YumRamNative" -as [type]'
    Assert-That ($workerText.Contains($nativeCheck)) 'The worker reads through the Windows call first and falls back to the slower way.'
    Assert-That ($null -ne ('YumRamNative' -as [type])) 'The Windows call is loaded for this test.'
    foreach($way in 'the Windows call','the fallback'){
        $oneText=if($way -eq 'the fallback'){ $workerText.Replace($nativeCheck,'$false') }else{ $workerText }
        $w=& { . ([scriptblock]::Create($oneText)); Get-MemoryFast }
        Assert-That ($null -ne $w -and [double]$w.TotalBytes -gt 0) ("The worker's reading works through {0}." -f $way)
        $trueUsedGB=[double]$w.UsedBytes/1GB
        Assert-That ($w.UsedGB -is [double] -and [math]::Abs([double]$w.UsedGB-$trueUsedGB) -lt 0.01) ("The worker's memory in use keeps its decimals through {0} (got {1}, true value {2:N3})." -f $way,$w.UsedGB,$trueUsedGB)
        $trueShare=[double]$w.UsedBytes/[double]$w.TotalBytes*100
        Assert-That ([math]::Abs([double]$w.UsedPercent-$trueShare) -lt 0.05) ("The worker's used share follows the true value through {0} (got {1}, true value {2:N2})." -f $way,$w.UsedPercent,$trueShare)
    }

    # 2c. The real clean-to-target function: what it reports. Its work is replaced here (nothing is trimmed, no memory is
    # read): Available goes from 7.5 to 7.63 GB against a goal of 8 GB.
    $script:Yum.Config['CleanupSettleMilliseconds']=0
    $script:Yum.Config['EnableTargetFallbackCleanup']=$false
    $script:Yum.Config['IntelligentServiceCleanupEnabled']=$false
    $script:Yum['ReclaimRequest']=$null; $script:Yum['CleanupSafeOnlyRequested']=$false
    $real=& {
        function Get-YumSnapshotCopy { [pscustomobject]@{Memory=[pscustomobject]@{TotalGB=16.0;AvailableGB=7.5;UsedGB=8.5;UsedPercent=53.1};Game=$null} }
        # These three are replaced, not tested. The coverage count (Tests\CoverageTest.ps1) does not take a stand-in
        # as a test, so they stay on the waiting list (Tests\coverage-baseline.txt).
        Set-Item -Path function:Get-YumGoalNowGB -Value { 8.0 }
        Set-Item -Path function:Invoke-YumIntelligentServiceStops -Value { param($AvailableGB,$TargetGB) 0 }
        Set-Item -Path function:Update-YumSnapshotMemory -Value { param($Memory) }
        function Get-YumModeProfile { [pscustomobject]@{Name='Balanced';PassLimit=1;CandidateScoreMinimum=65.0;OptionalApps=0;OptionalServices=0;FollowUpPasses=1} }
        function Invoke-YumCleanupCore { param([switch]$Force,[switch]$FollowUp,[switch]$SafeOnly,[switch]$FallbackMode) [pscustomobject]@{Success=$true;Processes=1;WorkingSetReduced=[int64]200MB;Candidates=@()} }
        function Get-YumMemoryTelemetry { [pscustomobject]@{TotalGB=16.0;AvailableGB=7.63;UsedGB=8.37;UsedPercent=52.3} }
        function Update-YumGlobalRetention { param($AvailableGainGB,$TrimmedMB) }
        function Save-YumReclaimLearning { $true }
        function Test-YumIsElevated { $false }
        Invoke-YumCleanupToTarget
    }
    Assert-That ($null -ne $real -and [bool]$real.Success -and -not [bool]$real.Skipped -and [int]$real.Processes -eq 1) 'The real clean-to-target function ran its one pass.'
    Assert-That ($real.AvailableImprovementGB -is [double] -and [math]::Abs([double]$real.AvailableImprovementGB-0.13) -lt 0.0001) ("The real result reports a 0.13 GB gain as 0.13 (got {0})." -f $real.AvailableImprovementGB)
    Assert-That ($real.TargetShortfallGB -is [double] -and [math]::Abs([double]$real.TargetShortfallGB-0.37) -lt 0.0001) ("The real result reports 0.37 GB still missing as 0.37 (got {0})." -f $real.TargetShortfallGB)
    Assert-That (-not [bool]$real.TargetReached -and [math]::Abs([double]$real.AfterAvailableGB-7.63) -lt 0.0001) 'The real result carries the reading after the clean.'

    # 3. The controller: no back-off after a real gain, back-off after none.
    $script:TestErrors=@(); $script:TestCalls=0; $script:TestAfterGB=7.5
    function Write-YumLogException { param($Context,$Exception) $script:TestErrors+=("{0}: {1}" -f $Context,$Exception.Message) }
    function Get-YumSnapshotCopy { [pscustomobject]@{Memory=[pscustomobject]@{TotalGB=16.0;AvailableGB=7.5;UsedGB=8.5;UsedPercent=53.1}} }
    function Test-YumGameRamHold { param($Snapshot) $false }
    function Get-YumPressureDecision { param($Memory,$Mode) [pscustomobject]@{ShouldClean=$true;Emergency=$false;Reason='test';StopTargetGB=8.0} }
    function Publish-YumCleanupResult { param($Result) }
    function Invoke-YumCleanupToTarget { param([switch]$Force,[switch]$SafeOnly)
        $script:TestCalls++
        [pscustomobject]@{Success=$true;Skipped=$false;TargetReached=$false;BeforeAvailableGB=7.5;AfterAvailableGB=$script:TestAfterGB;TargetGB=8.0
            AvailableImprovementGB=(Get-YumGainGB -From 7.5 -To $script:TestAfterGB)} }
    $script:Yum.MonitoringActive=$true
    $script:Yum.Config['TargetMaintenanceEnabled']=$true
    $script:Yum.GameSession=$null
    $script:Yum.CleanupRequested=$false; $script:Yum.CleanupForceRequested=$false; $script:Yum.CleanupSafeOnlyRequested=$false

    foreach($gain in 0.2,0.3,0.4){
        $script:TestAfterGB=7.5+$gain; $script:Yum.LastControllerClean=[datetime]::MinValue; $script:Yum.ControllerBackoffSeconds=45.0; $n=$script:TestCalls
        # A back-off left over from an earlier pass (45 s here) is cleared by a real gain.
        Invoke-YumBackgroundController
        Assert-That ($script:TestErrors.Count -eq 0) ("The controller ran without an error: {0}" -f ($script:TestErrors -join '; '))
        Assert-That ($script:TestCalls -eq $n+1) 'The controller ran one clean.'
        Assert-That ([double]$script:Yum.ControllerBackoffSeconds -eq 0) ("No back-off after a real {0} GB gain (back-off {1} s)." -f $gain,$script:Yum.ControllerBackoffSeconds)
    }
    # #119 counts cleans in a row that missed the goal (Tests\RepeatTrimGuardTest.ps1); this one is to be the first.
    Reset-YumCareMissState
    $script:TestAfterGB=7.5; $script:Yum.LastControllerClean=[datetime]::MinValue; $script:Yum.ControllerBackoffSeconds=0.0
    Invoke-YumBackgroundController
    Assert-That ($script:TestErrors.Count -eq 0) ("The controller ran without an error: {0}" -f ($script:TestErrors -join '; '))
    Assert-That ([double]$script:Yum.ControllerBackoffSeconds -eq 30) ("A clean that gained nothing still backs off 30 s (got {0})." -f $script:Yum.ControllerBackoffSeconds)

    # 4. The scan: a GB value never goes through [math]::Max/Min with a whole-number literal first.
    $rx=[regex]'\[math\]::(Max|Min)\(\s*-?[0-9]+\s*,'
    $gbValue=[regex]'GB|\$total-\$available|\$after-\$before|\$target-\$after|\$beforeSvc-\$before|\$distance/'
    $found=New-Object System.Collections.Generic.List[string]
    foreach($dir in 'Core','UI','App'){
        foreach($file in Get-ChildItem -LiteralPath (Join-Path $root $dir) -Filter *.ps1 -Recurse){
            $lines=[IO.File]::ReadAllLines($file.FullName)
            for($i=0;$i -lt $lines.Count;$i++){
                $line=$lines[$i]
                if($line.TrimStart().StartsWith('#')){ continue }
                foreach($hit in $rx.Matches($line)){
                    $start=$hit.Index+$hit.Length; $depth=1; $j=$start
                    while($j -lt $line.Length -and $depth -gt 0){ if($line[$j] -eq '('){$depth++}elseif($line[$j] -eq ')'){$depth--}; $j++ }
                    $argText=$line.Substring($start,[math]::Max(0,$j-$start-1))
                    if($gbValue.IsMatch($argText)){ $found.Add(('{0}:{1} {2}' -f $file.Name,($i+1),$line.Substring($hit.Index,[math]::Min(70,$line.Length-$hit.Index)))) }
                }
            }
        }
    }
    Assert-That ($found.Count -eq 0) ("A GB value goes through [math]::Max/Min with a whole-number literal first (write 0.0, or use Get-YumGainGB): {0}" -f ($found -join ' | '))

    $cleanup=[IO.File]::ReadAllText((Join-Path $root 'Core\Cleanup.ps1'))
    Assert-That ($cleanup.Contains('AvailableImprovementGB=(Get-YumGainGB -From $before -To $after)') -and $cleanup.Contains('$improvement=Get-YumGainGB -From $before -To $after') -and $cleanup.Contains('$shortfall=Get-YumGainGB -From $after -To $target')) 'Each automatic clean reports its gain and what is still missing through the helper.'
    foreach($name in 'Core\Telemetry.ps1','Core\TelemetryWorker.ps1'){
        Assert-That (-not [IO.File]::ReadAllText((Join-Path $root $name)).Contains('[math]::Max(0,$total-$available)')) ("{0}: memory in use keeps its decimals." -f $name)
    }
    'CleanGainDecimalTest passed.'
}
finally { try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction Stop }catch{} }
