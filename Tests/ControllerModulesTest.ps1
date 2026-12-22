#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (owner's log, QA): the controller worker loads only Get-YumControllerWorkerModules. A command those files call but
# do not define fails only when that line runs - "Get-YumOnBattery is not recognized" skipped every laptop's game checks
# since 5.28.8. This loads EXACTLY that list in a fresh runspace, as the worker does, and every Yum command the files call
# must be found there; the few that are not have a reason below and must stay out of the worker's reach.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){if(-not $Condition){throw $Message}}
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false

# Commands the controller's files call but do not load, each with why the worker never needs it.
$notLoaded=[ordered]@{
    'Test-YumScanFile'          ='file check: runs in the file guard''s own runspace (Start-YumFileGuardScan), which loads ClamAv.ps1 and YumScan.ps1 itself'
    'Move-YumToQuarantine'      ='file check: same runspace as Test-YumScanFile'
    'Get-YumStartupRows'        ='Invoke-YumNewSystemScan runs from the window, not from the worker'
    'Restore-YumCpuBalanceAll'  ='Start-YumGameCpuProfileTest runs from the window (the per-game CPU test button)'
    'Start-YumControllerWorker' ='starts the worker itself - called from the window (Start-YumControllerTimer, Request-YumSafeOptimization)'
    'Exit-YumApp'               ='Receive-YumQuitSignal runs on the window''s timer (Updates.ps1 is loaded for Guard''s updater check)'
    'Install-YumProtectedCopy'  ='Invoke-YumApplyStagedUpdate runs from the window when an update is installed'
    'Format-YumBytes'           ='Get-YumRecycleBinNote (Config.ps1) is asked by the window before several copies are removed, never by the worker'
    'Test-YumRunningProtected'  ='Invoke-YumApplyStagedUpdate runs from the window when an update is installed'
}

$clock=[Diagnostics.Stopwatch]::StartNew()
# The controller's modules are loaded ONCE, in a fresh runspace, exactly as the worker loads them; the runspace stays open
# for the real game session in section 5. (CI runs 3 tests at a time on a slow machine: loading and parsing once keeps
# this test well inside the runner's 120 s.)
$ctlRs=[runspacefactory]::CreateRunspace(); $ctlRs.ApartmentState='MTA'; $ctlRs.Open()
function Invoke-YumInControllerRunspace {
    param([scriptblock]$Script,[object[]]$Arguments=@())
    $ps=[powershell]::Create(); $ps.Runspace=$ctlRs
    try{
        [void]$ps.AddScript($Script.ToString()); foreach($a in $Arguments){ [void]$ps.AddArgument($a) }
        $out=@($ps.Invoke())
        if($ps.HadErrors){ throw ('In the controller''s runspace: ' + (@($ps.Streams.Error | ForEach-Object { $_.ToString() }) -join ' | ')) }
        return $out
    }finally{ $ps.Dispose() }
}
$astCache=@{}; $fileScan=@{}
function Get-YumFileAst {
    param([string]$Relative)
    if(-not $astCache.ContainsKey($Relative)){
        $tk=$null; $er=$null; $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot $Relative),[ref]$tk,[ref]$er)
        Assert-That (@($er).Count -eq 0) ('{0} does not parse.' -f $Relative)
        $astCache[$Relative]=$ast
    }
    return $astCache[$Relative]
}
function Get-YumFileFunctionNames {
    param([string[]]$Files)
    $names=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($f in $Files){ foreach($d in (Get-YumFileAst $f).FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] },$true)){ [void]$names.Add($d.Name) } }
    return ,$names
}

function Add-YumCallSet([string]$Owner,$Ast,[switch]$TopLevelOnly){
    $set=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($c in $Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] },$true)){
        # A script block handed to AddScript runs in a runspace of its own, with its own module list - not the worker's.
        $p=$c.Parent; $own=$false
        $inFn=$false; while($null -ne $p -and $p -ne $Ast){ if($p -is [System.Management.Automation.Language.FunctionDefinitionAst]){ $inFn=$true }; if($p -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and [string]$p.Member.Extent.Text -eq 'AddScript'){ $own=$true; break }; $p=$p.Parent }
        if($TopLevelOnly -and $inFn){ continue }   # a file's own load-time code; its functions are counted on their own
        $n=$c.GetCommandName(); if($n -and $n -match '^\w+-Yum'){ if($own){ [void]$set.Add('#own:'+$n) } else { [void]$set.Add($n) } }
    }
    $calls[$Owner]=$set
}
function Get-YumControllerScan {
    # Reads every Yum command the files of $Modules (and the worker loop) call, per caller, against $Loaded: the functions
    # the runspace has after loading them.
    param([string[]]$Modules,$Loaded)
    $loaded=$Loaded
    $defs=@{}; $calls=@{}
    foreach($m in $Modules){
        if(-not $fileScan.ContainsKey($m)){   # each file is read once, however many times the list is checked
            $saved=$calls; $calls=@{}; $fd=@{}
            $ast=Get-YumFileAst $m
            foreach($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] },$true)){ $fd[$f.Name]=$m; Add-YumCallSet $f.Name $f.Body }
            Add-YumCallSet ('<load '+$m+'>') $ast -TopLevelOnly
            $fileScan[$m]=@{Defs=$fd;Calls=$calls}; $calls=$saved
        }
        foreach($k in $fileScan[$m].Defs.Keys){ $defs[$k]=$m }
        foreach($k in $fileScan[$m].Calls.Keys){ $calls[$k]=$fileScan[$m].Calls[$k] }
    }
    $ctlText=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1'))
    $tk=$null; $er=$null; $cast=[System.Management.Automation.Language.Parser]::ParseInput($ctlText,[ref]$tk,[ref]$er)
    $worker=@($cast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:YumControllerWorkerScript' },$true)) | Select-Object -First 1
    Assert-That ($null -ne $worker) 'The controller worker script is found in Core\Controller.ps1.'
    Add-YumCallSet '<worker>' $worker.Right
    $called=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($k in $calls.Keys){ foreach($c in $calls[$k]){ if($c -notlike '#own:*'){ [void]$called.Add($c) } } }
    $missing=@($called | Where-Object { -not $loaded.Contains($_) -and -not $notLoaded.Contains($_) } | Sort-Object)
    return @{Loaded=$loaded;Defs=$defs;Calls=$calls;Called=$called;Missing=$missing}
}

$mods=@(Get-YumControllerWorkerModules)
Assert-That ($mods.Count -ge 14) ('The controller module list looks wrong: ' + ($mods -join ', '))
$ctlLoaded=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach($n in (Invoke-YumInControllerRunspace -Script {
        param([string]$Root,[string[]]$Modules)
        $ErrorActionPreference='Stop'
        foreach($relative in $Modules){ . (Join-Path $Root $relative) }   # as the worker does
        @(Get-Command -CommandType Function | ForEach-Object { $_.Name })
    } -Arguments @($repoRoot,[string[]]$mods))){ [void]$ctlLoaded.Add([string]$n) }
$scan=Get-YumControllerScan -Modules $mods -Loaded $ctlLoaded
$loaded=$scan.Loaded; $defs=$scan.Defs; $calls=$scan.Calls; $called=$scan.Called

Write-Host ('[{0} {1:N0}s]' -f '1',$clock.Elapsed.TotalSeconds)   # where it got to, if the runner stops it
# 1. Every command called is loaded, or listed above with its reason.
Assert-That (@($scan.Missing).Count -eq 0) ('The controller worker''s files call commands its modules do not load: ' + (@($scan.Missing) -join ', '))
# ... and the check does catch it: take a file the worker needs off the list and the missing commands are named.
foreach($case in @(@('Core\Telemetry.ps1','Get-YumOnBattery'),@('Core\Updates.ps1','Test-YumUpdateWorkPath'),@('Core\Config.ps1','Get-YumClamAvPaths'))){
    # The same check with that file off the list: what the runspace loaded, less the functions that file defines.
    $less=@($mods | Where-Object { $_ -ne $case[0] })
    $lessLoaded=New-Object 'System.Collections.Generic.HashSet[string]' ($ctlLoaded,[StringComparer]::OrdinalIgnoreCase)
    $lessLoaded.ExceptWith((Get-YumFileFunctionNames @($case[0])))
    $cut=Get-YumControllerScan -Modules $less -Loaded $lessLoaded
    Assert-That (@($cut.Missing) -contains $case[1]) ('Without {0} the check must name {1} (it named: {2}).' -f $case[0],$case[1],(@($cut.Missing) -join ', '))
}

Write-Host ('[{0} {1:N0}s]' -f '2',$clock.Elapsed.TotalSeconds)   # where it got to, if the runner stops it
# 2. The list stays honest: each listed command is still called, still not loaded, and out of the worker's reach.
$roots=@('<worker>') + @($calls.Keys | Where-Object { $_ -like '<load *' })
$reach=@{}; $queue=New-Object System.Collections.Queue; foreach($r in $roots){ $queue.Enqueue(@($r,$r)) }
while($queue.Count){
    $x=$queue.Dequeue(); if($reach.ContainsKey($x[0])){ continue }; $reach[$x[0]]=$x[1]
    foreach($c in $calls[$x[0]]){ if($c -like '#own:*'){ continue }; if($defs.ContainsKey($c)){ $queue.Enqueue(@($c,($x[1]+' > '+$c))) } elseif(-not $reach.ContainsKey($c)){ $reach[$c]=($x[1]+' > '+$c) } }
}
foreach($k in $notLoaded.Keys){
    $usedOwn=$false; foreach($s in $calls.Values){ if($s.Contains('#own:'+$k)){ $usedOwn=$true } }
    Assert-That ($called.Contains($k) -or $usedOwn) ('{0} is no longer called - take it off the list.' -f $k)
    Assert-That (-not $loaded.Contains($k)) ('{0} is loaded now - take it off the list.' -f $k)
    Assert-That (-not $reach.ContainsKey($k)) ('{0} is reachable from the controller worker ({1}) but not loaded there.' -f $k,[string]$reach[$k])
}

Write-Host ('[{0} {1:N0}s]' -f '3',$clock.Elapsed.TotalSeconds)   # where it got to, if the runner stops it
# 3. The commands of this fix, by name: the laptop game checks and Guard's two checks find them in the worker.
foreach($n in 'Get-YumOnBattery','Get-YumDeviceKind','Get-YumGameGpuCheck','Get-YumPowerModeName','Get-YumClamAvPaths','Test-YumUpdateWorkPath','Get-YumTrustedUpdateExe'){
    Assert-That ($loaded.Contains($n)) ('{0} is not loaded in the controller worker.' -f $n)
}
# The other runspaces that use the moved functions still find them.
$cpuMods=@([regex]::Matches(([regex]::Match([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\CpuBalance.ps1')),"AddArgument\(\[string\[\]\]@\(([^)]*)\)\)")).Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
Assert-That ($cpuMods -contains 'Core\CpuBalance.ps1') ('The CPU care worker''s module list is found: ' + ($cpuMods -join ', '))
$cpuFns=Get-YumFileFunctionNames $cpuMods
Assert-That ($cpuFns -contains 'Get-YumOnBattery' -and $cpuFns -contains 'Get-YumCpuCareLevel') 'The CPU care worker still finds Get-YumOnBattery (Strong on battery).'
$fgMods=@([regex]::Matches(([regex]::Match([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Guard.ps1')),"Test-YumScanFile -ErrorAction SilentlyContinue\)\)\{ foreach\(\`$m in ([^)]*)\)")).Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
Assert-That ($fgMods -contains 'Core\YumScan.ps1') ('The file guard''s module list is found: ' + ($fgMods -join ', '))
$fgFns=Get-YumFileFunctionNames $fgMods
Assert-That ($fgFns -contains 'Get-YumClamAvPaths' -and $fgFns -contains 'Move-YumToQuarantine' -and $fgFns -contains 'Test-YumScanFile') 'The file guard''s runspace still finds the quarantine folder, Move-YumToQuarantine and Test-YumScanFile.'
$upFns=Get-YumFileFunctionNames @('Core\Logging.ps1','Core\Updates.ps1')
Assert-That ($upFns -contains 'Add-YumTrustedUpdateExe' -and $upFns -contains 'Get-YumTrustedUpdateExe') 'The update download worker still finds the trusted-updater list.'
$g=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Guard.ps1'))
Assert-That ($g.Contains("try{ `$x+=(Get-YumClamAvPaths).Quarantine }catch{}")) 'Guard leaves its quarantine folder out of the file check.'

Write-Host ('[{0} {1:N0}s]' -f '4',$clock.Elapsed.TotalSeconds)   # where it got to, if the runner stops it
# 4. The game checks count as done only when they worked: one retry 30 s later, then left, one log line either way.
$lines=New-Object System.Collections.ArrayList
function Write-YumLog { param([string]$Message) [void]$lines.Add($Message) }
function Write-YumLogException { param([string]$Context,$Exception) [void]$lines.Add(('{0}: {1}' -f $Context,$Exception.Message)) }
function Get-YumGameGpuCheck { param([string]$ExePath) return $null }
function Get-YumGameExePath { param([int]$ProcessId) return '' }
function Get-YumPowerModeName { param([bool]$OnBattery) return $(if($OnBattery){'Battery saver test'}else{'Plugged in test'}) }
$snap=[pscustomobject]@{Memory=[pscustomobject]@{AvailableGB=8.0;TotalGB=16.0};Game=[pscustomobject]@{ProcessName='testgame';ProcessId=4242};CPU=10.0;GPU3D=0.0}
function New-YumTestSession { [void](Start-YumGameSession -Snapshot $snap -Name 'Test game' -Now ((Get-Date).AddSeconds(-10))); $s=$script:Yum.GameSession; $s.NextSample=(Get-Date).AddMinutes(5); return $s }

# a) always failing: tried twice (30 s apart), then left; one log line.
$script:failDevice=$true
function Get-YumDeviceKind { if($script:failDevice){ throw "The term 'Get-YumOnBattery' is not recognized" }; return 'Laptop' }
$lines.Clear(); $s=New-YumTestSession
Update-YumGameSession -Snapshot $snap
Assert-That (-not [bool]$s.Checked -and [int]$s.CheckTries -eq 1 -and [datetime]$s.CheckAfter -gt (Get-Date).AddSeconds(20)) 'A failed game check is not marked done; it waits 30 s.'
Update-YumGameSession -Snapshot $snap; Update-YumGameSession -Snapshot $snap
Assert-That ([int]$s.CheckTries -eq 1 -and $lines.Count -eq 0) 'It does not run again every tick, and nothing is logged yet.'
$s.CheckAfter=(Get-Date).AddSeconds(-1); Update-YumGameSession -Snapshot $snap
Assert-That ([bool]$s.Checked -and [int]$s.CheckTries -eq 2) 'After the second failure it is left for this game.'
for($i=0;$i -lt 5;$i++){ $s.CheckAfter=(Get-Date).AddSeconds(-1); Update-YumGameSession -Snapshot $snap }
Assert-That ([int]$s.CheckTries -eq 2 -and $lines.Count -eq 1 -and [string]$lines[0] -match 'failed twice' -and [string]$lines[0] -match 'not recognized') ('Exactly one log line for a game whose checks fail (log: {0}).' -f (@($lines) -join ' | '))

# b) failing once, then working: done, with one line that says so.
$lines.Clear(); $script:failDevice=$true; $s=New-YumTestSession
Update-YumGameSession -Snapshot $snap
$script:failDevice=$false; $s.CheckAfter=(Get-Date).AddSeconds(-1); Update-YumGameSession -Snapshot $snap
Assert-That ([bool]$s.Checked -and [string]$s.Device -eq 'Laptop' -and [string]$s.PowerMode -ne '' -and $lines.Count -eq 1 -and [string]$lines[0] -match 'second try') ('A check that works on the second try is done, with one line (log: {0}).' -f (@($lines) -join ' | '))

# c) a laptop whose checks work: charger, power mode, done the first time, no log line.
$lines.Clear(); $script:failDevice=$false; $s=New-YumTestSession
Update-YumGameSession -Snapshot $snap
Assert-That ([bool]$s.Checked -and [int]$s.CheckTries -eq 1 -and [string]$s.Device -eq 'Laptop' -and [string]$s.PowerMode -ne '' -and $lines.Count -eq 0) 'A laptop''s game checks run once, with no log line.'
Assert-That ($s.OnBattery -is [bool]) 'The charger reading is a yes/no.'
$script:Yum.GameSession=$null

Write-Host ('[{0} {1:N0}s]' -f '5',$clock.Elapsed.TotalSeconds)   # where it got to, if the runner stops it
# 5. The real thing, where it runs: the controller's own modules in a fresh runspace, a laptop game session, the real
#    Update-YumGameSession with the real battery, graphics-chip and power-mode checks. Only the device kind (this PC may
#    be a desktop) and the list of graphics chips (two, as on most gaming laptops) are given; nothing else is stood in.
try{
    $out=@(Invoke-YumInControllerRunspace -Script {
        param($Shared,[int]$GamePid)
        $ErrorActionPreference='Stop'
        $script:Yum=$Shared   # the modules are already loaded in this runspace (section 1), as in the worker
        $log=New-Object System.Collections.ArrayList
        function Write-YumLog { param([string]$Message) [void]$log.Add($Message) }
        function Write-YumLogException { param([string]$Context,$Exception) [void]$log.Add(('{0}: {1}' -f $Context,$Exception.Message)) }
        function Get-YumDeviceKind { return 'Laptop' }
        function Get-YumGpuList { return @([pscustomobject]@{Name='Intel(R) UHD Graphics';MemoryBytes=128MB},[pscustomobject]@{Name='NVIDIA GeForce RTX 3060 Laptop GPU';MemoryBytes=6GB}) }
        $snap=[pscustomobject]@{Memory=[pscustomobject]@{AvailableGB=8.0;TotalGB=16.0};Game=[pscustomobject]@{ProcessName='controllertestgame';ProcessId=$GamePid};CPU=10.0;GPU3D=0.0}
        [void](Start-YumGameSession -Snapshot $snap -Name 'Controller test game' -Now ((Get-Date).AddSeconds(-10)))
        $s=$script:Yum.GameSession; $s.NextSample=(Get-Date).AddMinutes(5)
        Update-YumGameSession -Snapshot $snap
        $r=@{Checked=[bool]$s.Checked;Tries=[int]$s.CheckTries;Device=[string]$s.Device;OnBattery=$s.OnBattery;Gpu=$s.Gpu;PowerMode=[string]$s.PowerMode}
        $r.Log=@($log)
        $r
    } -Arguments @($script:Yum,[int]$PID))
}finally{ $ctlRs.Dispose() }
$r=$out[-1]
Assert-That (@($r.Log | Where-Object { $_ -match 'not recognized' }).Count -eq 0) ('A command was not found in the controller''s runspace: ' + (@($r.Log) -join ' | '))
Assert-That ($r.Checked -and $r.Tries -eq 1 -and @($r.Log).Count -eq 0) ('The laptop game checks run once in the controller''s runspace, with no log line (log: {0}).' -f (@($r.Log) -join ' | '))
Assert-That ($r.Device -eq 'Laptop' -and $r.OnBattery -is [bool]) 'Device and charger are filled in.'
Assert-That ($null -ne $r.Gpu -and [string]$r.Gpu.State -in 'Good','Bad','Auto','Unknown' -and [string]$r.Gpu.Gpu -match 'NVIDIA') ('The graphics-chip check is filled in (got: {0}).' -f ($r.Gpu | Out-String).Trim())
Assert-That ($r.PowerMode -in 'Best performance','Balanced','Best power efficiency','Unknown') ('Windows'' power mode is filled in (got: "{0}").' -f $r.PowerMode)
# What would be shared from that laptop session (only if sharing is on) carries the graphics check and the power mode.
$saved=[pscustomobject]@{Name='Controller test game';Started=(Get-Date).AddMinutes(-30).ToString('o');Minutes=30.0;TopUps=0;FreedGB=0.0;StartAvailableGB=8.0;MinAvailableGB=7.5;CpuAvg=20;CpuMax=60;GpuMax=$null;PowerMode=[string]$r.PowerMode;VramPeakPct=$null;CommitPeakPct=$null;MaxTempC=$null;Priority='Kept';Device=[string]$r.Device;OnBattery=[bool]$r.OnBattery;GpuState=[string]$r.Gpu.State;GpuText=[string]$r.Gpu.Text;GpuPath='';CareLevel='Balanced';Local=$false}
$payload=New-YumGameSessionsPayload -Sessions @($saved) -Gpu 'NVIDIA GeForce RTX 3060 Laptop GPU' -RamGB 16
Assert-That ($null -ne $payload) 'A laptop session gives something to share.'
$row=@($payload.Games)[0]
Assert-That ([string]$row['GpuCheck'] -eq [string]$r.Gpu.State -and [string]$row['PowerMode'] -eq $r.PowerMode -and $row.Contains('OnBattery')) ('The shared row carries the graphics check, the power mode and the charger (row: {0}).' -f (ConvertTo-Json -InputObject $row -Compress))
$script:Yum.GameSession=$null

Write-Host ('ControllerModulesTest passed: {0} controller modules, {1} commands called, {2} listed as not needed by the worker ({3:N1} s).' -f $mods.Count,$called.Count,$notLoaded.Count,$clock.Elapsed.TotalSeconds)
