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
    'Test-YumRunningProtected'  ='Invoke-YumApplyStagedUpdate runs from the window when an update is installed'
}

function Get-YumModuleFunctions {
    # Loads exactly $Modules in a new runspace (as the worker does) and returns the function names defined there.
    param([string[]]$Modules)
    $rs=[runspacefactory]::CreateRunspace(); $rs.ApartmentState='MTA'; $rs.Open()
    $ps=[powershell]::Create(); $ps.Runspace=$rs
    try{
        [void]$ps.AddScript({
            param([string]$Root,[string[]]$Modules)
            $ErrorActionPreference='Stop'
            foreach($relative in $Modules){ . (Join-Path $Root $relative) }
            @(Get-Command -CommandType Function | ForEach-Object { $_.Name })
        }.ToString()).AddArgument($repoRoot).AddArgument([string[]]$Modules)
        $names=@($ps.Invoke())
        if($ps.HadErrors){ throw ('Loading the modules failed: ' + (@($ps.Streams.Error | ForEach-Object { $_.ToString() }) -join ' | ')) }
        return $names
    }finally{ $ps.Dispose(); $rs.Dispose() }
}

$mods=@(Get-YumControllerWorkerModules)
Assert-That ($mods.Count -ge 14) ('The controller module list looks wrong: ' + ($mods -join ', '))
$loaded=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach($n in (Get-YumModuleFunctions -Modules $mods)){ [void]$loaded.Add([string]$n) }

# Every Yum command called in those files (and in the worker loop itself), per caller.
$defs=@{}; $calls=@{}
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
foreach($m in $mods){
    $tk=$null; $er=$null; $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot $m),[ref]$tk,[ref]$er)
    Assert-That (@($er).Count -eq 0) ('{0} does not parse.' -f $m)
    foreach($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] },$true)){ $defs[$f.Name]=$m; Add-YumCallSet $f.Name $f.Body }
    Add-YumCallSet ('<load '+$m+'>') $ast -TopLevelOnly
}
$ctlText=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1'))
$tk=$null; $er=$null; $cast=[System.Management.Automation.Language.Parser]::ParseInput($ctlText,[ref]$tk,[ref]$er)
$worker=@($cast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:YumControllerWorkerScript' },$true)) | Select-Object -First 1
Assert-That ($null -ne $worker) 'The controller worker script is found in Core\Controller.ps1.'
Add-YumCallSet '<worker>' $worker.Right

# 1. Every command called is loaded, or listed above with its reason.
$called=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach($k in $calls.Keys){ foreach($c in $calls[$k]){ if($c -notlike '#own:*'){ [void]$called.Add($c) } } }
$missing=@($called | Where-Object { -not $loaded.Contains($_) -and -not $notLoaded.Contains($_) } | Sort-Object)
Assert-That ($missing.Count -eq 0) ('The controller worker''s files call commands its modules do not load: ' + ($missing -join ', '))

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

# 3. The commands of this fix, by name: the laptop game checks and Guard's two checks find them in the worker.
foreach($n in 'Get-YumOnBattery','Get-YumDeviceKind','Get-YumGameGpuCheck','Get-YumPowerModeName','Get-YumClamAvPaths','Test-YumUpdateWorkPath','Get-YumTrustedUpdateExe'){
    Assert-That ($loaded.Contains($n)) ('{0} is not loaded in the controller worker.' -f $n)
}
# The other runspaces that use the moved functions still find them.
$cpuMods=@([regex]::Matches(([regex]::Match([IO.File]::ReadAllText((Join-Path $repoRoot 'Core\CpuBalance.ps1')),"AddArgument\(\[string\[\]\]@\(([^)]*)\)\)")).Groups[1].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
Assert-That ($cpuMods -contains 'Core\CpuBalance.ps1') ('The CPU care worker''s module list is found: ' + ($cpuMods -join ', '))
$cpuFns=@(Get-YumModuleFunctions -Modules $cpuMods)
Assert-That ($cpuFns -contains 'Get-YumOnBattery' -and $cpuFns -contains 'Get-YumCpuCareLevel') 'The CPU care worker still finds Get-YumOnBattery (Strong on battery).'
$fgFns=@(Get-YumModuleFunctions -Modules @('Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\ClamAv.ps1','Core\YumScan.ps1'))
Assert-That ($fgFns -contains 'Get-YumClamAvPaths' -and $fgFns -contains 'Move-YumToQuarantine' -and $fgFns -contains 'Test-YumScanFile') 'The file guard''s runspace still finds the quarantine folder, Move-YumToQuarantine and Test-YumScanFile.'
$upFns=@(Get-YumModuleFunctions -Modules @('Core\Logging.ps1','Core\Updates.ps1'))
Assert-That ($upFns -contains 'Add-YumTrustedUpdateExe' -and $upFns -contains 'Get-YumTrustedUpdateExe') 'The update download worker still finds the trusted-updater list.'
$g=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Guard.ps1'))
Assert-That ($g.Contains("try{ `$x+=(Get-YumClamAvPaths).Quarantine }catch{}")) 'Guard leaves its quarantine folder out of the file check.'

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

Write-Host ('ControllerModulesTest passed: {0} controller modules, {1} commands called, {2} listed as not needed by the worker.' -f $mods.Count,$called.Count,$notLoaded.Count)
