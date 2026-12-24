#requires -Version 5.1
# 5.28.4 (GitHub #12): the shared RAM reclaim engine and "Play with YUMRAM" (prepare memory, then start the game).
#  1. Policies: Deep keeps the "busy right now" check; Game preparation protects unknown programs; the trim planner
#     is bounded and halves for programs that pulled their memory straight back.
#  2. The process pass on simulated programs: busy CPU, busy disk, unreadable activity, PID reused, identity changed
#     just before the trim, overlays / launcher / the game kept, time budget, action limit. Only the idle one is trimmed.
#  3. Global memory operations: Game preparation runs none; Deep keeps the cache while a game runs; one reclaim at a time.
#  4. Play: prepare-then-start, start when preparation ends, start anyway when it takes too long (fail open), never a
#     second preparation while a game runs, busy engine -> plain start, bad targets refused, the shortcut request file.
#  5. This PC, for real: a partial trim on a throwaway PowerShell holding ~300 MB keeps it running and trims about what
#     was asked; the activity sampler reads a real process.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
Initialize-YumConfig; $script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw $Message } }
$tmp=Join-Path $env:TEMP ('yum-prep-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
$oldDir=$script:Yum.ConfigDirectory; $script:Yum.ConfigDirectory=$tmp
$realReclaim=$script:YumReclaimApi.Clone(); $realLaunch=$script:YumGameLaunchApi.Clone()
$ping=$null; $holder=$null
try{
    # ---- 1. Policies and the trim planner
    $q=Get-YumReclaimPolicy -Mode Quick; $d=Get-YumReclaimPolicy -Mode Deep; $g=Get-YumReclaimPolicy -Mode GamePrep
    Assert-That ([double]$d.CpuPct -le [double]$q.CpuPct -and [double]$g.CpuPct -le [double]$q.CpuPct) 'Deep and Game preparation are never looser about busy programs than Free RAM.'
    Assert-That (-not [bool]$g.FullEmpty) 'Game preparation never empties a whole working set.'   # programs it can't look at: PromiseTrimTest, for every kind
    Assert-That (-not [bool]$d.FullEmpty) 'Emptying a whole working set is off unless ReclaimAllowFullEmpty is turned on.'
    Assert-That (@($g.Keep) -contains 'discord' -and @($g.Keep) -contains 'steamwebhelper' -and @($q.Keep) -contains 'obs64' -and -not (@($q.Keep) -contains 'discord')) 'Overlays kept everywhere; voice chat and launchers kept for games.'
    Assert-That ((Get-YumReclaimTrimBytes -WorkingSetBytes 1GB -Policy $q) -eq 256MB) 'Free RAM: a quarter.'
    Assert-That ((Get-YumReclaimTrimBytes -WorkingSetBytes 8GB -Policy $q) -eq 512MB) 'Free RAM: at most 512 MB per program.'
    Assert-That ((Get-YumReclaimTrimBytes -WorkingSetBytes 1GB -Policy $q -Learning ([pscustomobject]@{Samples=3;EwmaGainRatio=0.01})) -eq 128MB) 'Half as much for a program that pulled its memory back.'
    'Policies: OK'

    # ---- 2. The process pass on simulated programs
    $ping=Start-Process -FilePath (Join-Path $env:WINDIR 'System32\PING.EXE') -ArgumentList '-n','120','127.0.0.1' -WindowStyle Hidden -PassThru
    Start-Sleep -Milliseconds 300
    $script:FakeSnap=$null
    function Get-YumSnapshotCopy { $script:FakeSnap }
    $script:Trims=New-Object System.Collections.Generic.List[object]
    $script:Sim=@{}; $script:SimPath=@{}; $script:SimCalls=@{}
    function Add-Sim([int]$Id,[string]$Name,[object[]]$Samples,[string[]]$Paths=@('C:\x.exe')){ $script:Sim[$Id]=$Samples; $script:SimPath[$Id]=$Paths; $script:SimCalls[$Id]=0; [pscustomobject]@{PID=$Id;ProcessName=$Name;WorkingSetMB=800;Score=50;Reason='Idle.';HistoricalEffectiveness=$null;HistoricalSamples=0;CPU=0} }
    $c=@(
        (Add-Sim 101 'idleapp'   @(@(5,1000,100),@(5,1000,100),@(5,1000,100)))
        (Add-Sim 102 'busycpu'   @(@(5,1000,100),@(5,2000000,100)))
        (Add-Sim 103 'busydisk'  @(@(5,1000,100),@(5,1000,(100+50MB))))
        (Add-Sim 104 'secret'    @($null,$null))
        (Add-Sim 105 'reused'    @(@(5,1000,100),@(9,1000,100)))
        (Add-Sim 106 'swapped'   @(@(5,1000,100),@(5,1000,100),@(5,1000,100)) @('C:\a.exe','C:\b.exe'))
        (Add-Sim 107 'obs64'     @(@(5,1000,100),@(5,1000,100)))
        (Add-Sim 108 'thegame'   @(@(5,1000,100),@(5,1000,100),@(5,1000,100)))
        (Add-Sim 109 'mylauncher' @(@(5,1000,100),@(5,1000,100)))
    )
    $script:SimCands=$c
    $script:YumReclaimApi.Candidates={ param($TopN,$ForegroundPid,$GamePid,$MinimumWorkingSetMB) $script:SimCands }
    $script:YumReclaimApi.Sample={ param([int]$Id) $n=[int]$script:SimCalls[$Id]; $script:SimCalls[$Id]=$n+1; $a=@($script:Sim[$Id]); if($n -lt $a.Count){ $v=$a[$n] }else{ $v=$a[-1] }; if($null -eq $v){ return $null }; return [long[]]@($v) }
    $script:YumReclaimApi.ImagePath={ param([int]$Id) $p=@($script:SimPath[$Id]); $k=[math]::Min($p.Count-1,[math]::Max(0,[int]$script:SimCalls[$Id]-2)); [string]$p[$k] }
    $script:YumReclaimApi.Open={ param([int]$Id) Get-Process -Id $ping.Id }
    $script:YumReclaimApi.Trim={ param($Process,[int64]$ReduceBytes) $script:Trims.Add($ReduceBytes); [pscustomobject]@{Success=$true;Reason='Partly trimmed'} }
    $script:YumReclaimApi.Empty={ param($Process) throw 'Never empties a whole working set here.' }
    $script:YumReclaimApi.Wait={ param([int]$Ms) }
    $script:Yum.Config['ReclaimSettleMilliseconds']=0
    $script:FakeSnap=[pscustomobject]@{ForegroundProcessId=0;Game=[pscustomobject]@{Detected=$true;ProcessId=108;ProcessName='thegame'}}
    $r=Invoke-YumReclaimProcessPass -Mode GamePrep -ProtectNames @('mylauncher.exe')
    $why=@{}; foreach($row in $r.Rows){ $why[[string]$row.Process]=('{0}: {1}' -f $row.Result,$row.Reason) }
    Assert-That ($script:Trims.Count -eq 1 -and $why['PING'] -like 'Completed*') ('Only the idle program is trimmed: '+(($why.GetEnumerator() | ForEach-Object { $_.Key+' = '+$_.Value }) -join ' | '))
    Assert-That ($why['busycpu'] -like 'Skipped: Busy right now*') ('Busy CPU: '+$why['busycpu'])
    Assert-That ($why['busydisk'] -like 'Skipped: Reading or writing*') ('Busy disk: '+$why['busydisk'])
    Assert-That ($why['secret'] -like '*treated as busy*') ('Unreadable activity = busy: '+$why['secret'])
    Assert-That ($why['reused'] -like '*another program took its number*') ('PID reuse: '+$why['reused'])
    Assert-That ($why['swapped'] -like '*changed meanwhile*') ('Identity changed just before the trim: '+$why['swapped'])
    Assert-That ($why['obs64'] -like 'Skipped: Kept ready*' -and $why['mylauncher'] -like 'Skipped: Kept ready*') 'Overlay and the named launcher kept.'
    Assert-That ($why['thegame'] -like 'Skipped: In use or protected*') ('The running game is never trimmed: '+$why['thegame'])
    Assert-That ([int64]$script:Trims[0] -le 1GB -and [int64]$script:Trims[0] -gt 0) 'A bounded partial trim was asked.'
    # Free RAM now looks at the window in front once more right before each program: someone may have switched to it meanwhile.
    foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }; $script:Trims.Clear(); $front=(Get-Command Get-YumForegroundProcessId).ScriptBlock
    function Get-YumForegroundProcessId { 101 }
    $r=Invoke-YumReclaimProcessPass -Mode Quick; $row=@($r.Rows | Where-Object { [string]$_.Process -eq 'idleapp' })
    $row=@($r.Rows | Where-Object { [int]$_.PID -eq 101 })   # by its number: the stand-in for "Open" gives every trimmed one the same name
    Assert-That ($row.Count -eq 1 -and [string]$row[0].Result -eq 'Skipped' -and [string]$row[0].Reason -like 'In use or protected*') ('The program that came to the front meanwhile is left alone: {0}' -f (@($r.Rows | ForEach-Object { '{0} {1}: {2}, {3}' -f $_.PID,$_.Process,$_.Result,$_.Reason }) -join ' | '))
    Set-Item function:Get-YumForegroundProcessId -Value $front
    # Deep: the same busy checks (no bypass any more), and the time budget / action limit.
    foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }; $script:Trims.Clear(); $script:FakeSnap=$null
    $r=Invoke-YumReclaimProcessPass -Mode Deep
    Assert-That (@($r.Rows | Where-Object { $_.Process -eq 'busycpu' -and $_.Result -eq 'Skipped' }).Count -eq 1) 'Deep leaves a busy program alone too.'
    foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }; $script:Trims.Clear()
    $r=Invoke-YumReclaimProcessPass -Mode GamePrep -Deadline (Get-Date).AddSeconds(-1)
    Assert-That ($script:Trims.Count -eq 0 -and @($r.Rows | Where-Object { $_.Reason -eq 'Time budget used up.' }).Count -ge 1) 'Nothing after the time budget.'
    foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }; $script:Trims.Clear()
    $script:SimCands=@(); $r=Invoke-YumReclaimProcessPass -Mode Quick
    Assert-That ($script:Trims.Count -eq 0 -and $r.Actions -eq 0) 'No candidates: nothing done, no error.'
    $script:SimCands=$c
    'Process pass: OK'

    # ---- 3. Global memory operations and serialization
    $script:AreaCalls=New-Object System.Collections.Generic.List[string]
    function Invoke-YumNativeMemoryCommand { param($Command) $script:AreaCalls.Add([string]$Command); [pscustomobject]@{Success=$true;Reason=''} }
    function Invoke-YumCombineMemory { $script:AreaCalls.Add('Combine'); [pscustomobject]@{Success=$true;SavedMB=0;Reason=''} }
    function Test-YumIsElevated { $true }
    $script:Yum.Config.ReclaimLowPriorityStandby=$true; $script:Yum.Config.ReclaimStandbyList=$true; $script:Yum.Config.ReclaimSystemWorkingSet=$true; $script:Yum.Config.ReclaimModifiedPageList=$true
    foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }
    $res=Invoke-YumMemoryReclaim -Mode GamePrep -Force -ProtectNames @('thegame.exe') -BudgetSeconds 8
    Assert-That ($res.Mode -eq 'GamePrep' -and $script:AreaCalls.Count -eq 0 -and @($res.Rows | Where-Object { $_.Type -eq 'Memory Area' }).Count -eq 0) ('Game preparation runs no global memory operation: '+($script:AreaCalls -join ','))
    Assert-That ($null -ne $script:Yum['LastGamePrepUtc'] -and [string]$res.Summary -like 'Game preparation:*') 'The preparation is recorded (no second clean when the game is noticed).'
    $script:FakeSnap=[pscustomobject]@{ForegroundProcessId=0;Game=[pscustomobject]@{Detected=$true;ProcessId=108;ProcessName='thegame'}}
    foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }; $script:AreaCalls.Clear()
    $res=Invoke-YumMemoryReclaim -Mode Deep -Force
    Assert-That (-not ($script:AreaCalls -contains 'PurgeStandby') -and -not ($script:AreaCalls -contains 'EmptyWorkingSets') -and -not ($script:AreaCalls -contains 'FlushModifiedList')) ('Deep while a game runs keeps the cache and every working set: '+($script:AreaCalls -join ','))
    $script:FakeSnap=$null; foreach($k in @($script:SimCalls.Keys)){ $script:SimCalls[$k]=0 }; $script:AreaCalls.Clear()
    $res=Invoke-YumMemoryReclaim -Mode Deep -Force
    Assert-That ($script:AreaCalls -contains 'PurgeStandby') ('Deep with no game still purges the cache when turned on: '+($script:AreaCalls -join ','))
    $script:Yum.ReclaimRunning=$true
    $res=Invoke-YumMemoryReclaim -Mode GamePrep -Force
    Assert-That ([bool]$res.Skipped) 'One reclaim at a time.'
    $script:Yum.ReclaimRunning=$false
    $guard=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\MemoryReclaim.ps1'))
    Assert-That ($guard -match 'Cooldown\*2' -and $guard -match 'GameCount -gt 20' -and $guard -match 'Page Reads/sec') 'The anti-stutter guard backs off and stops when purging does not help.'
    $games=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\Games.ps1'))
    Assert-That ($games -match 'post-start detection' -and $games -match 'LastGamePrepUtc') 'A game noticed after it started is described as post-start detection; no second clean after a preparation.'
    'Global operations and serialization: OK'

    # ---- 4. Play with YUMRAM
    $exe=Join-Path $env:WINDIR 'System32\PING.EXE'
    Assert-That ((Test-YumGameLaunchTarget -Target $exe).Kind -eq 'Program') 'A program is a launch target.'
    Assert-That (-not (Test-YumGameLaunchTarget -Target (Join-Path $env:WINDIR 'win.ini')).Ok) 'A text file is not.'
    Assert-That ((Test-YumGameLaunchTarget -Target 'javascript://x').Reason -like '*not a game launcher link*') 'Unknown link kinds are refused.'
    $st=Test-YumGameLaunchTarget -Target 'steam://rungameid/730'; Assert-That ($st.Ok -or $st.Reason -like '*not installed*') 'Steam links: allowed when Steam is installed.'
    Assert-That ((Test-YumGameLaunchTarget -Target 'C:\nope\missing.exe').Reason -like '*not there any more*') 'A moved game is reported plainly.'
    $bad=$null; try{ ConvertTo-YumGameLaunch ([pscustomobject]@{Name='a/b';Target=$exe}) | Out-Null }catch{ $bad=$_.Exception.Message }; Assert-That ($bad -like '*short name*') 'Names that cannot be a shortcut are refused.'
    $pg=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Ping game';Target=$exe})
    Assert-That ($pg.GameExe -eq 'PING.EXE' -and $pg.Prepare) 'The game program name comes from the target; preparation on by default.'
    $dup=$null; try{ Save-YumGameLaunches -Games @($pg,$pg) }catch{ $dup=$_.Exception.Message }; Assert-That ($dup -like '*same name*') 'Duplicate names refused.'
    Save-YumGameLaunches -Games @($pg,(ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Quick one';Target=$exe;Prepare=$false})))
    Assert-That (@(Get-YumGameLaunches).Count -eq 2) 'Saved and read back.'

    $script:Started=New-Object System.Collections.Generic.List[string]; $script:Requests=0; $script:BusyNow=$false; $script:GameNow=$false
    $script:YumGameLaunchApi.Start={ param($Game,$Check) $script:Started.Add([string]$Game.Name) }
    $script:YumGameLaunchApi.Request={ param($Protect,$Budget) $script:Requests++; $script:LastProtect=@($Protect); $script:BusyNow=$true; $true }
    $script:YumGameLaunchApi.Busy={ $script:BusyNow }
    $script:YumGameLaunchApi.GameRunning={ $script:GameNow }
    $script:YumGameLaunchApi.Notify={ param($Text) $script:LastNote=$Text }
    $script:Yum['PendingPlay']=$null
    $r=Start-YumPreparedGame -Game $pg
    Assert-That ($r.Started -and $r.Prepared -and $script:Requests -eq 1 -and $script:Started.Count -eq 0 -and @($script:LastProtect) -contains 'PING.EXE') 'Play: prepare first, the game is not started yet, the game program is kept.'
    Assert-That (-not (Start-YumPreparedGame -Game $pg).Started) 'A second Play while one is starting does nothing.'
    Update-YumPendingPlay; Assert-That ($script:Started.Count -eq 0) 'Still preparing: not started yet.'
    $script:BusyNow=$false; Update-YumPendingPlay
    Assert-That ($script:Started.Count -eq 1 -and $null -eq $script:Yum['PendingPlay']) 'Started as soon as the preparation finished.'
    Update-YumPendingPlay; Assert-That ($script:Started.Count -eq 1) 'Started once.'
    $r=Start-YumPreparedGame -Game $pg -BudgetSeconds 2
    $script:Yum['PendingPlay'].Requested=[datetime]::UtcNow.AddSeconds(-30); Update-YumPendingPlay
    Assert-That ($script:Started.Count -eq 2 -and $script:LastNote -like '*took too long*') 'Fails open: the game starts when the preparation takes too long.'
    $script:BusyNow=$false; $script:GameNow=$true; $n=$script:Requests
    $r=Start-YumPreparedGame -Game $pg
    Assert-That ($r.Started -and -not $r.Prepared -and $script:Requests -eq $n -and $script:Started.Count -eq 3) 'A game already running: started without a second preparation.'
    $script:GameNow=$false; $script:BusyNow=$true
    $r=Start-YumPreparedGame -Game $pg
    Assert-That ($r.Started -and -not $r.Prepared -and $script:Requests -eq $n) 'Other RAM work running: plain start, nothing queued.'
    $script:BusyNow=$false
    $r=Start-YumPreparedGame -Game (ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Gone';Target='C:\nope\missing.exe'}))
    Assert-That (-not $r.Started -and $script:Started.Count -eq 4) 'A missing game is refused, nothing started.'
    [IO.File]::WriteAllText((Join-Path $tmp 'play-request.txt'),"Quick one`r`n")
    Invoke-YumPlayRequests
    Assert-That ($script:Started.Count -eq 5 -and $script:Started[-1] -eq 'Quick one' -and -not (Test-Path (Join-Path $tmp 'play-request.txt'))) 'The desktop shortcut request starts the named game.'
    $cs=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
    Assert-That ($cs -match 'mode == "--play"' -and $cs -match '"play-request.txt"') 'YUMRAM.exe --play hands the name to YUMRAM.'
    'Play with YUMRAM: OK'

    # ---- 5. This PC, for real
    $script:YumReclaimApi=$realReclaim.Clone()
    $sample=[YumRamProcActivity]::Sample($ping.Id)
    Assert-That ($null -ne $sample -and $sample[0] -gt 0 -and $sample[2] -ge 0) 'The activity sampler reads a real process.'
    Assert-That (([YumRamProcActivity]::ImagePath($ping.Id)) -like '*\PING.EXE') 'And its executable.'
    $ps=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $holder=Start-Process -FilePath $ps -ArgumentList '-NoProfile','-Command','$s=''x''*150MB; $t=$s.ToUpper(); Start-Sleep 60; $s.Length+$t.Length' -WindowStyle Hidden -PassThru
    $hp=$null; for($i=0;$i -lt 60;$i++){ Start-Sleep -Milliseconds 250; $hp=Get-Process -Id $holder.Id; if($hp.WorkingSet64 -gt 500MB){ break } }
    $before=[int64]$hp.WorkingSet64
    Assert-That ($before -gt 400MB) ('The test program holds memory ({0:N0} MB).' -f ($before/1MB))
    $tr=Invoke-YumReduceWorkingSet -Process $hp -ReduceBytes 200MB
    $hp.Refresh()
    Assert-That ($tr.Success -and -not $hp.HasExited) ('Partial trim worked and the program keeps running: '+$tr.Reason)
    Assert-That ([int64]$tr.Reduced -ge 150MB -and [int64]$tr.Reduced -le 260MB) ('About what was asked was trimmed: {0:N0} MB of 200.' -f ($tr.Reduced/1MB))
    'This PC: OK'
    'GamePrepTest passed'
} finally {
    $script:YumReclaimApi=$realReclaim; $script:YumGameLaunchApi=$realLaunch
    foreach($p in @($ping,$holder)){ try{ if($p -and -not $p.HasExited){ $p.Kill() } }catch{} }
    $script:Yum.ConfigDirectory=$oldDir
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
