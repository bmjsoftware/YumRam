#requires -Version 5.1
# 5.28.4 (GitHub #13): per-game CPU profiles.
#  1. Topology from Windows' data, never from numbering: hybrid P/E, AMD X3D (the large cache on the SECOND die), no SMT,
#     two processor groups. Presets appear only when the layout supports them.
#  2. Profile checks: Real-time never, names only, wait 0-300, import/export round trip, damaged files skipped.
#  3. The engine on a simulated PC: wait after start, one attempt per process, ownership (a value the game changed is
#     never put back), PID reuse, anti-cheat refusal (nothing left half-done), profile edited / turned off, YUMRAM
#     closing, crash recovery.
#  4. One owner per process: CPU care leaves profile programs alone and makes no core moves meanwhile; the global
#     game priority yields to a profile's priority.
#  5. This PC, for real: topology sanity, then CPU Sets / affinity / priority on a throwaway ping.exe started here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-gcp-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$realApi=$script:YumCpuApi.Clone()
function Set-SimTopology([object[]]$Sets,[object[]]$Caches){
    $script:SimSets=$Sets; $script:SimCaches=$Caches
    $script:YumCpuApi.List={ $script:SimSets }; $script:YumCpuApi.Caches={ $script:SimCaches }
    return (Get-YumCpuTopology -Refresh)
}
function New-Set([int]$Id,[int]$G,[int]$L,[int]$Core,[int]$Cache,[int]$Class=0){ [pscustomobject]@{Id=[uint32]$Id;Group=$G;Logical=$L;Core=$Core;Cache=$Cache;Numa=0;Class=$Class;Parked=$false;Allocated=$false} }
function New-Cache([int]$G,[uint64]$Mask,[int]$KB){ [pscustomobject]@{Group=$G;Mask=$Mask;SizeKB=$KB} }
try{
    # ---- 1. Topology
    # Intel hybrid: 2 P-cores with SMT (class 1) + 4 E-cores (class 0), one L3.
    $s=@(); $id=256
    foreach($l in 0..3){ $s+=New-Set ($id++) 0 $l ([int]([math]::Floor($l/2)*2)) 0 1 }
    foreach($l in 4..7){ $s+=New-Set ($id++) 0 $l $l 0 0 }
    $t=Set-SimTopology $s @(New-Cache 0 0xFF 24576)
    Assert-That ($t.Hybrid -and $t.Smt -and $t.Cores -eq 6) ('Hybrid layout: {0} cores, hybrid {1}, SMT {2}.' -f $t.Cores,$t.Hybrid,$t.Smt)
    $keys=@(Get-YumCpuPresets -Topology $t | ForEach-Object { $_.Key })
    Assert-That (($keys -contains 'PCores') -and ($keys -contains 'ECores') -and ($keys -contains 'OnePerCore') -and -not ($keys -match '^Cache:')) ('Hybrid presets: '+($keys -join ','))
    $pc=(Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset='PCores';Mode='CpuSets';Cpus=@()}) -Topology $t).Cpus
    Assert-That ((@($pc | ForEach-Object { $_.Key }) -join ',') -eq '0:0,0:1,0:2,0:3') 'P-cores = the higher efficiency class as Windows reports it.'
    $one=(Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset='OnePerCore';Mode='CpuSets';Cpus=@()}) -Topology $t).Cpus
    Assert-That ((@($one | ForEach-Object { $_.Key }) -join ',') -eq '0:0,0:2,0:4,0:5,0:6,0:7') 'One per core: first thread of each physical core (E-cores have one).'
    Assert-That (@(Get-YumCpuPresets -Topology $t | Where-Object { $_.Key -eq 'NoCpu01' })[0].Name -match 'whole first core') 'CPU 0 and CPU 1 named as one core when they are SMT siblings.'
    # AMD X3D: two 8-core dies with SMT; the 96 MB die is the SECOND one (numbering says nothing).
    $s=@(); $id=0
    foreach($l in 0..31){ $s+=New-Set ($id++) 0 $l ([int]([math]::Floor($l/2)*2)) $(if($l -lt 16){0}else{16}) 0 }
    $t=Set-SimTopology $s @((New-Cache 0 0x0000FFFF 32768),(New-Cache 0 ([uint64]4294901760) 98304))
    Assert-That ($t.BigCache -eq '0:16' -and -not $t.Hybrid) ('Large-cache die found from sizes: '+$t.BigCache)
    $big=@(Get-YumCpuPresets -Topology $t | Where-Object { $_.Name -match 'large-cache' })
    Assert-That ($big.Count -eq 1 -and $big[0].Key -eq 'Cache:0:16' -and $big[0].Name -match '96 MB') 'The large-cache preset is the 96 MB group.'
    $keys=@(Get-YumCpuPresets -Topology $t | ForEach-Object { $_.Key }); Assert-That (-not ($keys -contains 'PCores')) 'No P/E choice on a CPU without them.'
    Assert-That (@((Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset='Cache:0:16';Mode='Affinity';Cpus=@()}) -Topology $t).Cpus).Count -eq 16) 'Cache group = its 16 logical processors.'
    Assert-That ((Get-YumCpuTopologyText -Topology $t) -match '32 MB \+ 96 MB') 'Topology line names both cache sizes.'
    # No SMT, one cache: no one-per-core, no cache choice.
    $s=@(); foreach($l in 0..3){ $s+=New-Set (100+$l) 0 $l $l 0 0 }
    $t=Set-SimTopology $s @(New-Cache 0 0xF 8192)
    $keys=@(Get-YumCpuPresets -Topology $t | ForEach-Object { $_.Key }); Assert-That (-not ($keys -contains 'OnePerCore') -and -not ($keys -match '^Cache:')) ('No-SMT presets: '+($keys -join ','))
    Assert-That (@(Get-YumCpuPresets -Topology $t | Where-Object { $_.Key -eq 'NoCpu01' })[0].Name -notmatch 'whole first core') 'CPU 0 and 1 are two cores here.'
    # Two processor groups: labels name the group; hard affinity cannot span groups; CPU Sets can.
    $s=@(); foreach($l in 0..3){ $s+=New-Set (200+$l) 0 $l $l 0 0 }; foreach($l in 0..3){ $s+=New-Set (300+$l) 1 $l $l 0 0 }
    $t=Set-SimTopology $s @((New-Cache 0 0xF 8192),(New-Cache 1 0xF 8192))
    Assert-That ($t.Groups -eq 2 -and @($t.Cpus)[4].Label -eq 'Group 1 CPU 0' -and @($t.Cpus)[4].Key -eq '1:0') 'Processor groups are part of every key and label.'
    Assert-That ((Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset='NoCpu0';Mode='Affinity';Cpus=@()}) -Topology $t).Error -match 'one processor group') 'Hard affinity refused across groups.'
    Assert-That (@((Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset='NoCpu0';Mode='CpuSets';Cpus=@()}) -Topology $t).Cpus).Count -eq 7) 'CPU Sets work across groups.'
    Assert-That ((Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset='PCores';Mode='CpuSets';Cpus=@()}) -Topology $t).Error -match 'does not fit') 'A preset the layout does not support is refused, not guessed.'
    $t=Set-SimTopology @() @(); Assert-That (-not $t.Supported -and (Get-YumCpuTopologyText -Topology $t) -match 'cannot be used') 'No CPU Set data: said plainly.'
    'Topology: OK'

    # ---- 2. Profile checks
    $chk={ param($h) (ConvertTo-YumGameCpuProfile ([pscustomobject]$h)).Problems -join ' ' }
    Assert-That ((& $chk @{Name='x';Programs=@('game');Priority='Realtime'}) -match 'Real-time priority is never used') 'Real-time is refused.'
    Assert-That ((& $chk @{Name='x';Programs=@('C:\Games\game.exe')}) -match 'without a folder') 'Paths are refused (exact .exe names only).'
    Assert-That ((& $chk @{Name='x';Programs=@('game');DelaySeconds=301}) -match '0 to 300') 'Wait is limited.'
    Assert-That ((& $chk @{Name='x';Programs=@();}) -match 'at least one program') 'A program is required.'
    Assert-That ((& $chk @{Name='x';Programs=@('game');Mode='None';Priority='Unchanged'}) -match 'changes nothing') 'A profile that changes nothing is refused.'
    Assert-That ((& $chk @{Name='x';Programs=@('game');Preset='Custom';Cpus=@()}) -match 'Tick at least one') 'Custom needs a processor.'
    $ok=(ConvertTo-YumGameCpuProfile ([pscustomobject]@{Name='OW';Programs=@('Overwatch.exe',' overwatch ');Preset='NoCpu0'}))
    Assert-That ($ok.Problems.Count -eq 0 -and (@($ok.Profile.Programs) -join ',') -eq 'overwatch' -and $ok.Profile.Priority -eq 'Unchanged' -and $ok.Profile.Mode -eq 'CpuSets') 'Names are cleaned; defaults: CPU Sets, priority unchanged.'
    Assert-That (-not $script:YumCpuPriorityClasses.Contains('Realtime') -and -not $script:YumCpuPriorityClasses.Contains('RealTime')) 'No Real-time priority class exists for profiles.'
    $src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\GameCpuProfiles.ps1'))+[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\GameCpuProfilesDialog.ps1'))
    Assert-That ($src -notmatch '\[Diagnostics\.ProcessPriorityClass\]::RealTime' -and $src -match 'if \(cls == 0x100\) return 87') 'The native helper refuses Real-time even if asked.'
    Assert-That ((Save-YumGameCpuProfiles -Profiles @($ok.Profile,$ok.Profile)) -match 'Two profiles') 'Duplicate names are refused.'
    Assert-That ((Save-YumGameCpuProfiles -Profiles @($ok.Profile)) -eq '') 'Saved.'
    $ex=Join-Path $tmp 'export.json'; Export-YumGameCpuProfiles -Path $ex
    $im=Import-YumGameCpuProfiles -Path $ex; Assert-That (@($im.Profiles).Count -eq 1 -and $im.Profiles[0].Name -eq 'OW' -and @($im.Problems).Count -eq 0) 'Export / import round trip.'
    Set-Content -LiteralPath $ex -Value '{"Schema":1,"Profiles":[{"Name":"Bad","Programs":["g"],"Priority":"Realtime"},{"Name":"Good","Programs":["g"],"Preset":"NoCpu0"}]}'
    $im=Import-YumGameCpuProfiles -Path $ex; Assert-That (@($im.Profiles).Count -eq 1 -and @($im.Problems).Count -eq 1) 'Import keeps the valid ones and says which were skipped.'
    Set-Content -LiteralPath $ex -Value 'import asyncio'; Assert-That (@((Import-YumGameCpuProfiles -Path $ex).Problems)[0] -match 'not valid JSON') 'A non-profile file is refused.'
    Set-Content -LiteralPath (Get-YumGameCpuProfilePath) -Value '{ broken'; Assert-That (@(Get-YumGameCpuProfiles).Count -eq 0) 'A damaged profile file is skipped, not half-used.'
    'Profile checks: OK'

    # ---- 3. Engine on a simulated PC (8 logical: 4 cores with SMT)
    $s=@(); foreach($l in 0..7){ $s+=New-Set (256+$l) 0 $l ([int]([math]::Floor($l/2)*2)) 0 0 }
    $t=Set-SimTopology $s @(New-Cache 0 0xFF 16384)
    $script:Sim=@{}   # pid -> @{Name;Start;Sets;Mask;Prio;Deny;Calls}
    $script:SimCalls=New-Object System.Collections.Generic.List[string]
    function Add-SimProc([int]$Id,[string]$Name,[int64]$Start=1000,[switch]$Deny){ $script:Sim[$Id]=@{Name=$Name;Start=$Start;Sets=@();Mask=[uint64]0xFF;Prio=[uint32]0x20;Deny=[bool]$Deny} }
    $script:YumCpuApi.Processes={ @($script:Sim.Keys | ForEach-Object { [pscustomobject]@{Id=$_;Name=$script:Sim[$_].Name} }) }
    $script:YumCpuApi.StartTime={ param($ProcessId) if($script:Sim.ContainsKey($ProcessId)){ $script:Sim[$ProcessId].Start }else{ -1 } }
    $script:YumCpuApi.GetSets={ param($ProcessId) if(-not $script:Sim.ContainsKey($ProcessId)){ return @{Error=87;Ids=@()} }; $p=$script:Sim[$ProcessId]; if($p.Deny){ return @{Error=5;Ids=@()} }; @{Error=0;Ids=@($p.Sets)} }
    $script:YumCpuApi.SetSets={ param($ProcessId,$Ids) $script:SimCalls.Add("sets $ProcessId "+(@($Ids) -join ',')); $p=$script:Sim[$ProcessId]; if($p.Deny){ return 5 }; $p.Sets=@($Ids); 0 }
    $script:YumCpuApi.GetMask={ param($ProcessId) $p=$script:Sim[$ProcessId]; if($p.Deny){ return @{Error=5;Mask=0;System=0} }; @{Error=0;Mask=$p.Mask;System=[uint64]0xFF} }
    $script:YumCpuApi.SetMask={ param($ProcessId,$Mask) $script:SimCalls.Add("mask $ProcessId $Mask"); $p=$script:Sim[$ProcessId]; if($p.Deny){ return 5 }; $p.Mask=[uint64]$Mask; 0 }
    $script:YumCpuApi.GetPrio={ param($ProcessId) $p=$script:Sim[$ProcessId]; if($p.Deny){ return @{Error=5;Class=0} }; @{Error=0;Class=$p.Prio} }
    $script:YumCpuApi.SetPrio={ param($ProcessId,$Class) $script:SimCalls.Add("prio $ProcessId $Class"); $p=$script:Sim[$ProcessId]; if($p.Deny){ return 5 }; $p.Prio=[uint32]$Class; 0 }
    $reset={ $script:Yum.Remove('GameCpu'); $script:Yum['GameCpuRestricts']=$false; Remove-Item -LiteralPath (Get-YumGameCpuStatePath) -ErrorAction SilentlyContinue; $script:Sim.Clear(); $script:SimCalls.Clear() }
    & $reset
    [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Game';Programs=@('game','gamehelper');Preset='OnePerCore';Mode='CpuSets';Priority='AboveNormal';DelaySeconds=5}))
    $now=Get-Date '2026-12-10 20:00:00'
    Add-SimProc 4000 'Game'; Add-SimProc 4100 'notepad'
    Invoke-YumGameCpuProfileTick -Now $now
    Assert-That ($script:SimCalls.Count -eq 0) 'Nothing during the wait after start.'
    Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(6)
    Assert-That ((@($script:Sim[4000].Sets) -join ',') -eq '256,258,260,262' -and $script:Sim[4000].Prio -eq 0x8000) ('Applied after the wait: sets {0}, prio {1:X}.' -f (@($script:Sim[4000].Sets) -join ','),$script:Sim[4000].Prio)
    Assert-That ($script:Sim[4100].Prio -eq 0x20 -and @($script:Sim[4100].Sets).Count -eq 0) 'Other programs untouched.'
    Assert-That ([bool]$script:Yum['GameCpuRestricts'] -and (Test-Path -LiteralPath (Get-YumGameCpuStatePath))) 'Recorded on disk before the change; CPU care told.'
    Assert-That ((Get-YumGameCpuStatus 'Game').Text -match 'applied to Game \(PID 4000\): CPU Sets: 4 of 8 logical processors, priority above normal') ('Status: '+(Get-YumGameCpuStatus 'Game').Text)
    $n=$script:SimCalls.Count; Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(9); Assert-That ($script:SimCalls.Count -eq $n) 'Applied once, not every tick.'
    # The game changes its own priority: that value is the game's now - never put back, never re-applied.
    $script:Sim[4000].Prio=[uint32]0x80
    Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(30)
    Assert-That ((Get-YumGameCpuStatus 'Game').Text -match 'changed its priority after YUMRAM set it') 'A change by the game is noticed and reported.'
    # A helper starts later.
    Add-SimProc 4200 'GameHelper'
    Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(33); Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(39)
    Assert-That (@($script:Sim[4200].Sets).Count -eq 4) 'Helper programs named in the profile get it too.'
    # YUMRAM closes: processors back for both; the game's own priority choice stays.
    $r=Restore-YumGameCpuProfiles -Reason 'test'
    Assert-That ($r -eq 2 -and @($script:Sim[4000].Sets).Count -eq 0 -and @($script:Sim[4200].Sets).Count -eq 0 -and $script:Sim[4000].Prio -eq 0x80 -and $script:Sim[4200].Prio -eq 0x20) ('Restore on close: sets cleared, game''s own priority kept (prio {0:X}).' -f $script:Sim[4000].Prio)
    Assert-That (-not (Test-Path -LiteralPath (Get-YumGameCpuStatePath)) -and -not [bool]$script:Yum['GameCpuRestricts']) 'State file gone after restore.'
    'Apply / ownership / restore: OK'

    # PID reuse: the program closes and another starts with the same PID - nothing is "put back" on the newcomer.
    & $reset; [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Game';Programs=@('game');Preset='NoCpu0';Mode='Affinity'}))
    Add-SimProc 5000 'Game' 1000; Invoke-YumGameCpuProfileTick -Now $now
    Assert-That ($script:Sim[5000].Mask -eq [uint64]0xFE) ('Hard affinity without CPU 0: {0:X}' -f $script:Sim[5000].Mask)
    $script:Sim[5000]=@{Name='Other';Start=[int64]2000;Sets=@();Mask=[uint64]0xFE;Prio=[uint32]0x20;Deny=$false}
    $n=$script:SimCalls.Count; Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(3); [void](Restore-YumGameCpuProfiles)
    Assert-That ($script:SimCalls.Count -eq $n -and $script:Sim[5000].Mask -eq [uint64]0xFE) 'A reused PID is never touched (start time differs).'
    # Anti-cheat refuses: nothing half-done, reported, not retried.
    & $reset; [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='AC';Programs=@('acgame');Preset='NoCpu0';Priority='AboveNormal'}))
    Add-SimProc 6000 'acgame' -Deny; Invoke-YumGameCpuProfileTick -Now $now; Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(3)
    Assert-That ((Get-YumGameCpuStatus 'AC').Text -match 'protected by its anti-cheat' -and @($script:SimCalls | Where-Object { $_ -like '* 6000*' }).Count -le 1 -and (Get-YumGameCpuState).Records.Count -eq 0) ('Anti-cheat: reported once, nothing left. Calls: '+($script:SimCalls -join '; '))
    # Priority allowed but CPU Sets refused (partial refusal): all or nothing.
    & $reset; [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Half';Programs=@('half');Preset='NoCpu0';Priority='AboveNormal'}))
    Add-SimProc 6100 'half'; $script:YumCpuApi.SetSets={ param($ProcessId,$Ids) $script:SimCalls.Add("sets $ProcessId"); 5 }
    Invoke-YumGameCpuProfileTick -Now $now
    Assert-That ($script:Sim[6100].Prio -eq 0x20 -and (Get-YumGameCpuStatus 'Half').Text -match 'protected') 'A refused step leaves nothing changed.'
    $script:YumCpuApi.SetSets={ param($ProcessId,$Ids) $script:SimCalls.Add("sets $ProcessId "+(@($Ids) -join ',')); $p=$script:Sim[$ProcessId]; if($p.Deny){ return 5 }; $p.Sets=@($Ids); 0 }
    # Profile turned off while the game runs: put back within the next tick.
    & $reset; [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Live';Programs=@('live');Preset='NoCpu01';Priority='BelowNormal'}))
    Add-SimProc 7000 'live'; Invoke-YumGameCpuProfileTick -Now $now
    Assert-That (@($script:Sim[7000].Sets).Count -eq 6 -and $script:Sim[7000].Prio -eq 0x4000) 'Live profile applied.'
    [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Live';Enabled=$false;Programs=@('live');Preset='NoCpu01';Priority='BelowNormal'}))
    Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(3)
    Assert-That (@($script:Sim[7000].Sets).Count -eq 0 -and $script:Sim[7000].Prio -eq 0x20) 'Turned off: put back right away.'
    # Edited: old settings back first, then the new ones.
    [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Live';Programs=@('live');Preset='OnePerCore'}))
    Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(6)
    Assert-That (@($script:Sim[7000].Sets).Count -eq 4 -and $script:Sim[7000].Prio -eq 0x20) 'Edited: the new profile applies cleanly.'
    # Crash: YUMRAM disappears with the change in place; the next start puts it back from game-cpu-state.json.
    $script:Yum.Remove('GameCpu')
    Invoke-YumGameCpuProfileTick -Now $now.AddSeconds(9)
    Assert-That ($script:SimCalls -contains 'sets 7000 ') 'Crash recovery: the recorded change is undone at the next start.'
    'PID reuse / anti-cheat / live edits / crash: OK'

    # ---- 4. One owner per process
    $gc=Get-YumGameCpuState; $gc.Pids[7000]=$true
    $why=Test-YumCpuBalanceEligible -P ([pscustomobject]@{Name='live';Id=7000;SessionId=1;Priority='Normal';Path=''}) -ForegroundPid 1 -ForegroundName 'x' -GamePid 0 -Settings ([pscustomobject]@{Exclusions=@()})
    Assert-That ($why -eq 'per-game CPU profile') ('CPU care leaves profile programs alone: '+$why)
    $cb=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\CpuBalance.ps1'))
    Assert-That ($cb -match "\`$profileOwnsCores=\[bool\]\`$script:Yum\['GameCpuRestricts'\]" -and $cb -match 'if\(-not \$profileOwnsCores -and \$effLevel') 'No CPU care core moves while a profile limits a game.'
    [void](Save-YumGameCpuProfiles -Profiles @([pscustomobject]@{Name='Prio';Programs=@('powershell');Mode='None';Priority='Normal'}))
    $old=$script:Yum.Config.GamePriority; $script:Yum.Config.GamePriority='High'; $script:Yum.GameSession=[hashtable]::Synchronized(@{})
    try{ $me=Get-Process -Id $PID; $before=$me.PriorityClass; [void](Set-YumGamePriority -Process $me); $me.Refresh(); Assert-That ($me.PriorityClass -eq $before -and $script:Yum.GameSession['Priority'] -eq 'Profile') 'The global game priority yields to the profile.' }finally{ $script:Yum.Config.GamePriority=$old; $script:Yum.GameSession=$null }
    $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1')); Assert-That ($mw -match "Restore-YumGameCpuProfiles -Reason 'YUMRAM closed'") 'Restored when YUMRAM closes.'
    $ctl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Controller.ps1')); Assert-That ($ctl -match 'Invoke-YumGameCpuProfileTick' -and $ctl -match "'Core\\GameCpuProfiles\.ps1'") 'The controller runs the profiles.'
    'One owner: OK'

    # ---- 4b. "Test this profile": 1 % lows decide; noise is called noise; one run proves nothing.
    $row={ param($c,$k,$v) [pscustomobject]@{Case=$c;Candidate=$k;Low1Fps=$v} }
    $v=Get-YumCpuProfileVerdict -Rows @((& $row 'A' 'Default' 100),(& $row 'A' 'Default' 104),(& $row 'A' 'Default' 98),(& $row 'A' 'Profile' 120),(& $row 'A' 'Profile' 118),(& $row 'A' 'Profile' 125))
    Assert-That ($v.Overall -eq 'Better' -and $v.Cases[0].Change -eq 20) ('Clearly better: '+$v.Overall)
    $v=Get-YumCpuProfileVerdict -Rows @((& $row 'A' 'Default' 100),(& $row 'A' 'Default' 130),(& $row 'A' 'Profile' 120),(& $row 'A' 'Profile' 125))
    Assert-That ($v.Overall -eq 'Same' -and $v.Text -match 'noise') 'Overlapping runs: no clear difference.'
    $v=Get-YumCpuProfileVerdict -Rows @((& $row 'A' 'Default' 100),(& $row 'A' 'Profile' 150))
    Assert-That ($v.Overall -eq 'Same') 'One run each is never called a win.'
    $v=Get-YumCpuProfileVerdict -Rows @((& $row 'A' 'Default' 100),(& $row 'A' 'Default' 101),(& $row 'A' 'Profile' 130),(& $row 'A' 'Profile' 131),(& $row 'B' 'Default' 100),(& $row 'B' 'Default' 101),(& $row 'B' 'Profile' 70),(& $row 'B' 'Profile' 72))
    Assert-That ($v.Overall -eq 'Worse' -and $v.Text -match 'leave this choice off') 'Worse anywhere = not recommended.'
    Assert-That ((Start-YumGameCpuProfileTest -GameProfile ([pscustomobject]@{Name='x';Mode='None';Preset='All';Cpus=@()}) -NoPrompt).Reason -match 'nothing to compare') 'Nothing to test without a processor choice.'
    $bench=[IO.File]::ReadAllText((Join-Path $repoRoot 'Tools\Bench-CpuCare.ps1'))
    Assert-That ($bench -match 'if\(\$CpuProfileTest\)' -and $bench -match "Level 'Off' -Choice" -and $bench -match 'Sort-Object \{ \$rnd\.Next\(\) \}' -and $bench -match 'Get-YumCpuProfileVerdict') 'The benchmark A/B mode: CPU care off, random order, shared verdict.'
    'Profile test verdicts: OK'

    # ---- 5. This PC, for real
    $script:YumCpuApi=$realApi.Clone(); & $reset
    $t=Get-YumCpuTopology -Refresh
    if(-not $t.Supported){ 'This PC: CPU Sets not reported (VM?) - real part skipped.' }
    else{
        Assert-That (@($t.Cpus).Count -eq [Environment]::ProcessorCount) ('Every logical processor once: {0} vs {1}.' -f @($t.Cpus).Count,[Environment]::ProcessorCount)
        Assert-That (@($t.Cpus | ForEach-Object { $_.Key } | Sort-Object -Unique).Count -eq @($t.Cpus).Count) 'Keys are unique.'
        '  This PC: '+(Get-YumCpuTopologyText -Topology $t)
        $p=Start-Process -FilePath (Join-Path $env:WINDIR 'System32\PING.EXE') -ArgumentList '-n','30','127.0.0.1' -WindowStyle Hidden -PassThru
        try{
            Start-Sleep -Milliseconds 300
            # What it started with (a CI runner can start child programs at another priority, or with CPU Sets).
            $p.Refresh(); $prio0=[string]$p.PriorityClass; $sets0=(@((& $script:YumCpuApi.GetSets $p.Id).Ids) | Sort-Object) -join ','
            $want=$(if($prio0 -eq 'BelowNormal'){'AboveNormal'}else{'BelowNormal'})
            $prof=[pscustomobject]@{Name='Real';Enabled=$true;Programs=@('ping');Mode='CpuSets';Preset=$(if(@($t.Cpus).Count -gt 1){'NoCpu0'}else{'All'});Cpus=@();Priority=$want;DelaySeconds=0}
            $r=Invoke-YumGameCpuApply -GameProfile $prof -ProcessId $p.Id -Name 'ping' -Topology $t
            Assert-That ($null -ne $r) ('Applied for real: '+(Get-YumGameCpuStatus 'Real').Text)
            $p.Refresh(); Assert-That ([string]$p.PriorityClass -eq $want) ('Priority really changed: {0} -> {1}.' -f $prio0,$p.PriorityClass)
            if(@($t.Cpus).Count -gt 1){ $c=& $script:YumCpuApi.GetSets $p.Id; Assert-That (@($c.Ids).Count -eq @($t.Cpus).Count-1) 'CPU Sets really set.' }
            [void](Restore-YumGameCpuRecord -Record $r); $p.Refresh()
            $c=& $script:YumCpuApi.GetSets $p.Id
            Assert-That ([string]$p.PriorityClass -eq $prio0 -and ((@($c.Ids) | Sort-Object) -join ',') -eq $sets0) ('Everything back for real: priority {0} (was {1}), CPU Sets [{2}] (was [{3}]).' -f $p.PriorityClass,$prio0,(@($c.Ids) -join ','),$sets0)
            if($t.Groups -eq 1 -and @($t.Cpus).Count -gt 1){
                $prof.Mode='Affinity'; $prof.Priority='Unchanged'; $before=[uint64][int64]$p.ProcessorAffinity
                $r=Invoke-YumGameCpuApply -GameProfile $prof -ProcessId $p.Id -Name 'ping' -Topology $t; $p.Refresh()
                Assert-That (([uint64][int64]$p.ProcessorAffinity -band 1) -eq 0) 'Hard affinity really without CPU 0.'
                [void](Restore-YumGameCpuRecord -Record $r); $p.Refresh(); Assert-That ([uint64][int64]$p.ProcessorAffinity -eq $before) 'Affinity back for real.'
            }
        }finally{ try{ Stop-Process -Id $p.Id -ErrorAction SilentlyContinue }catch{} }
    }
    # 5.28.5: @(Get-Content | ConvertFrom-Json) wrapped a JSON array as ONE item in PS 5.1, so a crash with 2+ game
    # processes restored nothing and the game history got garbled. Read-YumJsonList reads every item and unwraps old files.
    $jl=Join-Path $tmp 'list.json'
    '[{"Pid":1},{"Pid":2}]' | Set-Content $jl
    if(@(Read-YumJsonList -Path $jl).Count -ne 2){ throw 'A JSON list with two records must read as two.' }
    '{"value":[{"value":[{"Pid":1},{"Pid":2}],"Count":2},{"Pid":3}],"Count":2}' | Set-Content $jl
    if((@(Read-YumJsonList -Path $jl) | ForEach-Object { $_.Pid }) -join ',' -ne '1,2,3'){ throw 'A history garbled by the old bug must be unwrapped in order.' }
    '[]' | Set-Content $jl
    if(@(Read-YumJsonList -Path $jl).Count -ne 0){ throw 'An empty list reads as empty.' }
    'GameCpuProfilesTest passed'
}finally{
    $script:YumCpuApi=$realApi; $script:Yum.ConfigDirectory=$oldDir; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
