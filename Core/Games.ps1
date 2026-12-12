# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
function Test-YumNameInList {
    param([string]$Name,[string[]]$List)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $clean = $Name -replace '\.exe$',''
    foreach ($item in @($List)) { if ($clean -ieq [string]$item) { return $true } }
    return $false
}

function Find-YumGameProcess {
    if (-not [bool]$script:Yum.Config.AutoDetectGames) { return $null }
    try {
        foreach ($p in Get-Process -ErrorAction Stop) {
            try {
                if ($p.Id -eq $PID) { continue }
                if (Test-YumNameInList $p.ProcessName @($script:Yum.Config.KnownGames)) { return $p }
                $path='';try{$path=$p.MainModule.FileName}catch{}
                $lp=[string]$path.ToLowerInvariant()
                # Conservative heuristic: only treat executables inside common game install roots as games.
                # Launchers/helpers are excluded so YUMRAM does not mistake them for the active game.
                $launcher=($p.ProcessName -match 'Steam|EpicGamesLauncher|EpicWebHelper|RiotClient|Battle\.net|UbisoftConnect|EADesktop|GOGGalaxy|XboxPcApp')
                if(-not $launcher -and ($lp -match '\\steamapps\\common\\|\\epic games\\|\\riot games\\|\\games\\')) {
                    return $p
                }
            } catch { }
        }
    } catch { }
    return $null
}

function Get-YumGameSnapshot {
    $game = Find-YumGameProcess
    if ($null -eq $game) {
        return [pscustomobject]@{ ProcessId=0; ProcessName=$null; Detected=$false }
    }
    return [pscustomobject]@{ ProcessId=[int]$game.Id; ProcessName=$game.ProcessName; Detected=$true }
}

function Set-YumGamePriority {
    param([System.Diagnostics.Process]$Process)
    if ($null -eq $Process) { return $false }
    $preference = [string]$script:Yum.Config.GamePriority
    # 5.28.4 (GitHub #13): a per-game CPU profile that sets a priority owns it for that game (one owner per process).
    try { $gp = Get-YumGameCpuProfileFor -Name ([string]$Process.ProcessName); if ($null -ne $gp -and [string]$gp.Priority -ne 'Unchanged') { Set-YumGameSessionValue 'Priority' 'Profile'; return $true } } catch { }
    if ($preference -eq 'KeepExisting') { Set-YumGameSessionValue 'Priority' 'Kept'; return $true }
    # 5.27.5: anti-cheat (Easy Anti-Cheat, BattlEye, nProtect GameGuard...) strips the "set information" right from
    # every handle to the game, so the change is refused (access denied). Remembered per game: asked once, then
    # YUMRAM relies on holding background programs back instead (CPU care), which anti-cheat does not block.
    $key = ([string]$Process.ProcessName).ToLowerInvariant()
    try { if ($script:Yum.GamePriorityBlocked.ContainsKey($key)) { Set-YumGameSessionValue 'Priority' 'Blocked'; return $false } } catch { }
    try {
        $priority = switch ($preference) {
            'Normal' { [Diagnostics.ProcessPriorityClass]::Normal }
            'AboveNormal' { [Diagnostics.ProcessPriorityClass]::AboveNormal }
            'High' { [Diagnostics.ProcessPriorityClass]::High }
            default { [Diagnostics.ProcessPriorityClass]::AboveNormal }
        }
        $Process.PriorityClass = $priority
        Write-YumLog ("Game priority set: {0} -> {1}" -f $Process.ProcessName,$preference)
        Set-YumGameSessionValue 'Priority' 'Raised'
        return $true
    } catch {
        $denied = $false
        $e = $_.Exception; while ($null -ne $e) { if (($e -is [System.ComponentModel.Win32Exception] -and $e.NativeErrorCode -eq 5) -or $e -is [System.UnauthorizedAccessException]) { $denied = $true }; $e = $e.InnerException }
        if ($denied) {
            try { $script:Yum.GamePriorityBlocked[$key] = $true } catch { }
            Set-YumGameSessionValue 'Priority' 'Blocked'
            Write-YumLog ("Game priority: {0} is protected by its anti-cheat (access denied) - background programs are held back instead." -f $Process.ProcessName)
        } else {
            Set-YumGameSessionValue 'Priority' 'Failed'
            Write-YumLogException 'Game priority failed' $_.Exception
        }
        return $false
    }
}

#------------------------------------------------------------------ 5.27.5: game sessions
# From the in-game test (Helldivers 2, 16 GB laptop, 8 GB goal): the goal could never be reached while the game held
# ~4.5 GB, so YUMRAM trimmed background programs about every 35 s and they grew straight back. Research (ISLC,
# Process Lasso SmartTrim, Razer Cortex): act when memory is really short, rarely otherwise, never on the game.
#  - Game goal: measured ~25 s after the game starts (after the start-of-game clean): the free RAM this PC actually
#    reaches with this game running, never above the user's goal and never below GameMinimumAvailableGB. It rises again
#    if the game gives memory back. Back to the normal goal when the game closes.
#  - Top-ups at most every GameTopUpMinutes; below GameMinimumAvailableGB right away.
#  - Programs that grew straight back before (learned) are left alone while a game runs.
#  - A short local report of the session (nothing is sent anywhere).
function Set-YumGameSessionValue([string]$Name,$Value){ try { $s=$script:Yum.GameSession; if($null -ne $s){ $s[$Name]=$Value } } catch { } }

function Test-YumGameQuiet {
    # 5.27.5: $true while a game runs, so YUMRAM's own background jobs wait (weekly disk clean, ClamAV list updates
    # and download checks - one loads ~1 GB for half a minute - and the reachable-RAM estimate). GameQuietMode=false
    # turns this off.
    try{ if($script:Yum.Config.Contains('GameQuietMode') -and -not [bool]$script:Yum.Config.GameQuietMode){ return $false } }catch{}
    try{ return ($null -ne $script:Yum.GameSession -or [bool]$script:Yum.GameWasRunning) }catch{ return $false }
}

function Get-YumGameFloorGB {
    $floor=2.0
    try{ if($script:Yum.Config.Contains('GameMinimumAvailableGB')){ $floor=[double]$script:Yum.Config.GameMinimumAvailableGB } }catch{}
    try{ $floor=[math]::Min($floor,[double]$script:Yum.Config.MinimumAvailableGB) }catch{}
    return [math]::Max(0.5,$floor)
}

function Get-YumEffectiveGoalGB {
    # The free-RAM goal automatic care works toward right now: the game goal while a game session runs.
    $goal=[double]$script:Yum.Config.MinimumAvailableGB
    try{
        $s=$script:Yum.GameSession
        # Until it is measured the normal goal stays, so the start-of-game clean aims for the full goal.
        if($null -ne $s -and $null -ne $s['GoalGB']){ return [math]::Min($goal,[double]$s['GoalGB']) }
    }catch{}
    return $goal
}

function Get-YumDeviceKind {
    # 'Laptop' or 'Desktop' (cached). Chassis type first (portable / laptop / notebook / tablet / convertible...),
    # then Windows' own PC type (2 = mobile), then whether a battery is fitted.
    try{ if($script:Yum.Contains('DeviceKind') -and $script:Yum.DeviceKind){ return [string]$script:Yum.DeviceKind } }catch{}
    $kind='Desktop'
    try{
        $portable=@(8,9,10,11,12,14,18,21,30,31,32)
        $ch=@((Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes | ForEach-Object { [int]$_ })
        if(@($ch | Where-Object { $portable -contains $_ }).Count -gt 0){ $kind='Laptop' }
        elseif([int](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).PCSystemType -eq 2){ $kind='Laptop' }
        elseif(@(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue).Count -gt 0 -and -not (@($ch | Where-Object { @(3,4,5,6,7,13,15,16,24,35,36) -contains $_ }).Count)){ $kind='Laptop' }
    }catch{}
    try{ $script:Yum.DeviceKind=$kind }catch{}
    return $kind
}

function Get-YumOnBattery {
    # $true when a laptop runs on its battery (Win32_Battery BatteryStatus 1 = discharging), else $false.
    try{ foreach($b in @(Get-CimInstance Win32_Battery -ErrorAction Stop)){ if([int]$b.BatteryStatus -eq 1){ return $true } } }catch{}
    return $false
}

function Get-YumGameGpuCheck {
    # On PCs with two graphics chips (a laptop's built-in one plus NVIDIA/AMD), Windows decides per app which one a
    # game uses. GpuPreference=2 in HKCU\Software\Microsoft\DirectX\UserGpuPreferences (what Settings > Display >
    # Graphics writes) means "High performance". Returns $null when there is nothing to say.
    param([string]$ExePath)
    try{
        $gpus=@(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { [string]$_.Name -notmatch '(?i)basic display|remote|virtual|parsec|meta|idd' })
        $fast=@($gpus | Where-Object { [string]$_.Name -match '(?i)nvidia|geforce|rtx|gtx|radeon rx|radeon pro|arc a|arc b' })
        if($gpus.Count -lt 2 -or $fast.Count -lt 1){ return $null }
        $fastName=[string]$fast[0].Name
        if([string]::IsNullOrWhiteSpace($ExePath)){ return [pscustomobject]@{State='Unknown';Gpu=$fastName;Path='';Text=('This PC has two graphics chips. Check in Settings > Display > Graphics that the game uses the {0}.' -f $fastName)} }
        $pref=$null; try{ $pref=[string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -Name $ExePath -ErrorAction Stop).$ExePath }catch{}
        if($pref -match 'GpuPreference=2;'){ return [pscustomobject]@{State='Good';Gpu=$fastName;Path=$ExePath;Text=('Runs on the {0} (High performance).' -f $fastName)} }
        if($pref -match 'GpuPreference=1;'){ return [pscustomobject]@{State='Bad';Gpu=$fastName;Path=$ExePath;Text=('Set to Power saving - it runs on the slower built-in graphics, not the {0}.' -f $fastName)} }
        return [pscustomobject]@{State='Auto';Gpu=$fastName;Path=$ExePath;Text=('Windows picks the graphics chip itself. Choosing the {0} makes sure it never runs on the slower built-in one.' -f $fastName)}
    }catch{ return $null }
}

function Set-YumGameGpuPreference {
    # One click: the game uses the fast graphics chip from its next start (per user, no administrator).
    param([Parameter(Mandatory)][string]$ExePath)
    if(-not [IO.File]::Exists($ExePath)){ return $false }
    try{
        $k='HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
        if(-not (Test-Path -LiteralPath $k)){ New-Item -Path $k -Force | Out-Null }
        New-ItemProperty -LiteralPath $k -Name $ExePath -Value 'GpuPreference=2;' -PropertyType String -Force | Out-Null
        Write-YumLog ("Graphics preference: {0} -> High performance" -f $ExePath)
        return $true
    }catch{ Write-YumLogException 'Graphics preference failed' $_.Exception; return $false }
}

function Get-YumGameExePath {
    param([int]$ProcessId)
    try{ $p=[string](Get-CimInstance Win32_Process -Filter ("ProcessId={0}" -f $ProcessId) -ErrorAction Stop).ExecutablePath; if($p){ return $p } }catch{}
    try{ return [string](Get-Process -Id $ProcessId -ErrorAction Stop).MainModule.FileName }catch{}
    return ''
}

function Get-YumCpuZoneTempC {
    # Windows' thermal zones (the hottest one; on laptops it sits at the CPU). $null when the PC does not report one.
    try{
        $cat=New-Object System.Diagnostics.PerformanceCounterCategory('Thermal Zone Information')
        $all=$cat.ReadCategory(); $hp=$all['High Precision Temperature']; $useHp=($null -ne $hp -and $hp.Count -gt 0); $src=if($useHp){$hp}else{$all['Temperature']}
        $best=$null; foreach($k in @($src.Keys)){ $raw=[double]$src[$k].RawValue; $c=if($useHp){$raw/10.0-273.15}else{$raw-273.15}; if($c -gt 5 -and $c -lt 125 -and ($null -eq $best -or $c -gt $best)){ $best=$c } }
        if($null -ne $best){ return [math]::Round($best,0) }
    }catch{}
    return $null
}

function Start-YumGameSession {
    param([Parameter(Mandatory)]$Snapshot)
    $avail=0.0; try{ $avail=[double]$Snapshot.Memory.AvailableGB }catch{}
    $s=[hashtable]::Synchronized(@{
        Name=[string]$Snapshot.Game.ProcessName; ProcessId=[int]$Snapshot.Game.ProcessId; Started=(Get-Date)
        UserGoalGB=[double]$script:Yum.Config.MinimumAvailableGB; GoalGB=$null; GoalMeasured=$false
        StartAvailableGB=$avail; MinAvailableGB=$avail; Samples=0; CpuSum=0.0; CpuMax=0.0; GpuMax=0.0; GpuSamples=0; MaxTempC=$null
        TopUps=0; FreedGB=0.0; LastTopUp=[datetime]::MinValue; Priority=''; Device=''; OnBattery=$false; Gpu=$null; NextSample=(Get-Date).AddSeconds(5); Checked=$false
        Community=$null })
    $script:Yum.GameSession=$s
    # 5.28.7: what other players' shared results say about this game on PCs with as much memory as this one.
    try{ $tot=0.0; try{ $tot=[double]$Snapshot.Memory.TotalGB }catch{}; $s.Community=Get-YumCommunityGameInfo -Game ([string]$s.Name) -TotalGB $tot }catch{}
}

function Get-YumRamBand {
    # Memory size groups used for shared game results: 8, 16, 32 or 64+ GB.
    param([double]$TotalGB)
    if($TotalGB -le 0){ return '' }
    if($TotalGB -le 9){ return '8' }; if($TotalGB -le 17){ return '16' }; if($TotalGB -le 33){ return '32' }
    return '64+'
}

function Get-YumCommunityGameInfo {
    # 5.28.7: the shared results for one game on PCs in this memory group, from the weekly public file (Games section),
    # only when 3 or more different PCs agree and "Use game results shared by other people" is on. $null otherwise.
    # RunsLow: free memory usually drops under 1.5 GB or needs 2+ top-ups an hour. HotLaptops/HotDesktops: most of them
    # reached 95 / 90 C. No network here: the file is downloaded by Update-YumCommunityKnowledge.
    param([string]$Game,[double]$TotalGB,[int]$MinPcs=3,$Doc=$null)
    try{
        if([string]::IsNullOrWhiteSpace($Game)){ return $null }
        $use=$true; try{ if($script:Yum.Config.Contains('CommunityUseShared')){ $use=[bool]$script:Yum.Config['CommunityUseShared'] } }catch{}
        if(-not $use -and $null -eq $Doc){ return $null }
        if($null -eq $Doc){
            $p=Join-Path ([string]$script:Yum.ConfigDirectory) 'cpu-community.json'
            if(-not (Test-Path -LiteralPath $p)){ return $null }
            $stamp=(Get-Item -LiteralPath $p).LastWriteTimeUtc.Ticks
            $c=$script:Yum['GameCommunityCache']
            if($null -eq $c -or [int64]$c.Stamp -ne $stamp){ $c=@{Stamp=$stamp;Doc=(Get-Content -LiteralPath $p -Raw | ConvertFrom-Json)}; $script:Yum['GameCommunityCache']=$c }
            $Doc=$c.Doc
        }
        if($null -eq $Doc -or $null -eq $Doc.PSObject.Properties['Games']){ return $null }
        $band=Get-YumRamBand -TotalGB $TotalGB; $name=($Game -replace '\.exe$','')
        $row=@($Doc.Games | Where-Object { $null -ne $_ -and [string]$_.Game -ieq $name -and [string]$_.RamBand -eq $band -and [int]$_.Pcs -ge $MinPcs }) | Select-Object -First 1
        if($null -eq $row){ return $null }
        return [pscustomobject]@{Game=[string]$row.Game;RamBand=$band;Pcs=[int]$row.Pcs
            RunsLow=([double]$row.LowFreeGB -lt 1.5 -or [double]$row.TopUpsPerHour -ge 2)
            HotLaptops=([double]$row.HotLaptopShare -ge 0.5); HotDesktops=([double]$row.HotDesktopShare -ge 0.5)}
    }catch{ return $null }
}

function Update-YumGameSession {
    # Called about once a second by the controller while the game runs; does real work every ~5-15 s.
    param([Parameter(Mandatory)]$Snapshot)
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    $now=Get-Date
    try{
        if(-not [bool]$s.Checked -and ($now-[datetime]$s.Started).TotalSeconds -ge 3){
            # One-time checks a few seconds in (CIM / registry, ~0.2 s, off the UI thread).
            $s.Checked=$true
            $s.Device=Get-YumDeviceKind
            if($s.Device -eq 'Laptop'){ $s.OnBattery=Get-YumOnBattery }
            $s.Gpu=Get-YumGameGpuCheck -ExePath (Get-YumGameExePath -ProcessId ([int]$s.ProcessId))
        }
        if($now -lt [datetime]$s.NextSample){ return }
        $s.NextSample=$now.AddSeconds(10)
        $avail=[double]$Snapshot.Memory.AvailableGB
        $s.Samples=[int]$s.Samples+1
        $cpu=0.0; try{ $cpu=[double]$Snapshot.CPU }catch{}; $s.CpuSum=[double]$s.CpuSum+$cpu; if($cpu -gt [double]$s.CpuMax){ $s.CpuMax=$cpu }
        # 5.28.6 (GitHub #40): the graphics reading is only taken while it is wanted (Overview on screen, or a game running -
        # UI\MainWindow.ps1), so an older one could be left from before the game. Only readings taken during the game count.
        try{ $lg=$null; if($null -ne $script:Yum.TelemetryCache){ $lg=$script:Yum.TelemetryCache['LastGpu'] }; if($null -ne $lg -and [datetime]$lg -gt [datetime]$s.Started){ $g=[double]$Snapshot.GPU3D; $s.GpuSamples=[int]$s.GpuSamples+1; if($g -gt [double]$s.GpuMax){ $s.GpuMax=$g } } }catch{}
        if($avail -lt [double]$s.MinAvailableGB){ $s.MinAvailableGB=$avail }
        if(([int]$s.Samples % 3) -eq 1){ $t=Get-YumCpuZoneTempC; if($null -ne $t -and ($null -eq $s.MaxTempC -or $t -gt [double]$s.MaxTempC)){ $s.MaxTempC=$t } }
        $floor=Get-YumGameFloorGB; $user=[double]$script:Yum.Config.MinimumAvailableGB; $s.UserGoalGB=$user
        $reach=[math]::Round($avail-0.25,1)
        if(-not [bool]$s.GoalMeasured -and ($now-[datetime]$s.Started).TotalSeconds -ge 25){
            $s.GoalGB=[math]::Max($floor,[math]::Min($user,$reach)); $s.GoalMeasured=$true
            Write-YumLog ("Game goal for {0}: {1:N1} GB free (normal goal {2:N1} GB; measured {3:N1} GB with the game running)." -f $s.Name,[double]$s.GoalGB,$user,$avail)
        } elseif([bool]$s.GoalMeasured -and $reach -gt ([double]$s.GoalGB+0.5)){
            $s.GoalGB=[math]::Min($user,$reach)   # the game gave memory back: aim higher again
        }
    }catch{ try{ Write-YumLogException 'Game session update failed' $_.Exception }catch{} }
}

function Add-YumGameSessionTopUp {
    param($Result)
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    try{ $s.LastTopUp=Get-Date; $s.TopUps=[int]$s.TopUps+1; $s.FreedGB=[double]$s.FreedGB+[math]::Max(0.0,[double]$Result.AvailableImprovementGB) }catch{}
}

function Get-YumGameSessionPath { Join-Path $script:Yum.ConfigDirectory 'game-sessions.json' }

function Stop-YumGameSession {
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    $script:Yum.GameSession=$null
    try{
        $mins=[math]::Round(((Get-Date)-[datetime]$s.Started).TotalMinutes,1)
        $gpuState=''; $gpuText=''; $gpuPath=''; try{ if($null -ne $s.Gpu){ $gpuState=[string]$s.Gpu.State; $gpuText=[string]$s.Gpu.Text; $gpuPath=[string]$s.Gpu.Path } }catch{}
        # 5.28.7: the CPU care level in use, so shared game results can tell which level suits which game and PC.
        $care='Balanced'; try{ $c=$script:Yum.Config; if($c.Contains('CpuBalanceEnabled') -and -not [bool]$c['CpuBalanceEnabled']){ $care='Off' }elseif($c.Contains('CpuCareLevel') -and [string]$c['CpuCareLevel'] -in 'Gentle','Balanced','Strong'){ $care=[string]$c['CpuCareLevel'] } }catch{}
        $r=[pscustomobject]@{
            Name=[string]$s.Name; Started=([datetime]$s.Started).ToString('o'); Minutes=$mins
            UserGoalGB=[double]$s.UserGoalGB; GameGoalGB=$(if($null -ne $s.GoalGB){[double]$s.GoalGB}else{$null})
            StartAvailableGB=[math]::Round([double]$s.StartAvailableGB,2); MinAvailableGB=[math]::Round([double]$s.MinAvailableGB,2)
            TopUps=[int]$s.TopUps; FreedGB=[math]::Round([double]$s.FreedGB,2)
            CpuAvg=$(if([int]$s.Samples -gt 0){[math]::Round([double]$s.CpuSum/[int]$s.Samples,0)}else{$null}); CpuMax=[math]::Round([double]$s.CpuMax,0); GpuMax=$(if([int]$s.GpuSamples -gt 0){[math]::Round([double]$s.GpuMax,0)}else{$null})
            MaxTempC=$s.MaxTempC; Priority=[string]$s.Priority; Device=[string]$s.Device; OnBattery=[bool]$s.OnBattery
            GpuState=$gpuState; GpuText=$gpuText; GpuPath=$gpuPath; CareLevel=$care
            Community=$(if($null -ne $s.Community){ $s.Community }else{ $null }) }
        $script:Yum.GameSessionLast=$r
        if($mins -ge 1){
            $path=Get-YumGameSessionPath; $list=@()
            if(Test-Path -LiteralPath $path){ try{ $list=@(Read-YumJsonList -Path $path) }catch{ $list=@() } }
            $list=@(@($list)+@($r) | Select-Object -Last 20)
            $tmp="$path.tmp"; ConvertTo-Json -InputObject @($list) -Depth 4 | Set-Content -LiteralPath $tmp -Encoding UTF8; Move-Item -LiteralPath $tmp -Destination $path -Force
            # 5.28.7: the window shares these (opted in) or asks once, after a few games (UI\CommunityDialog.ps1).
            try{ $script:Yum['CommunityGamesPending']=$true }catch{}
        }
        Write-YumLog ("Game session: {0}, {1} min, {2} top-ups freed {3:N2} GB, lowest free {4:N1} GB, hottest {5}." -f $r.Name,$mins,$r.TopUps,$r.FreedGB,$r.MinAvailableGB,$(if($null -ne $r.MaxTempC){"$($r.MaxTempC) °C"}else{'n/a'}))
    }catch{ try{ Write-YumLogException 'Game session report failed' $_.Exception }catch{} }
}

function Read-YumJsonList {
    # 5.28.5: the items of a JSON array file. In Windows PowerShell 5.1, @(Get-Content | ConvertFrom-Json) wraps the
    # whole array as ONE item, so appending and saving wrote {"value":[...],"Count":n} and the history got garbled.
    # Files already written that way are unwrapped (however deep) so their sessions come back.
    param([string]$Path)
    $d=Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $out=New-Object Collections.Generic.List[object]
    $todo=New-Object Collections.Generic.Stack[object]
    $items=@($d | ForEach-Object { $_ }); [array]::Reverse($items); foreach($i in $items){ $todo.Push($i) }
    while($todo.Count){
        $x=$todo.Pop()
        if($null -eq $x){ continue }
        $names=@($x.PSObject.Properties | ForEach-Object { $_.Name })
        if($names.Count -eq 2 -and $names -contains 'value' -and $names -contains 'Count'){
            $inner=@($x.value | ForEach-Object { $_ }); [array]::Reverse($inner); foreach($i in $inner){ $todo.Push($i) }; continue
        }
        $out.Add($x)
    }
    return $out.ToArray()   # callers wrap in @(); a leading comma would wrap the list again
}

function Get-YumLastGameSession {
    try{ if($null -ne $script:Yum.GameSessionLast){ return $script:Yum.GameSessionLast } }catch{}
    try{ $path=Get-YumGameSessionPath; if(Test-Path -LiteralPath $path){ $l=@(Read-YumJsonList -Path $path); if($l.Count){ $script:Yum.GameSessionLast=$l[-1]; return $l[-1] } } }catch{}
    return $null
}

function Format-YumGameSessionLine {
    # One line for the Overview, e.g. "Helldivers2 · 48 min · 2 top-ups (0.6 GB) · hottest 91 °C".
    param($Session)
    if($null -eq $Session){ return '' }
    $parts=@([string]$Session.Name, ('{0:N0} min' -f [double]$Session.Minutes))
    $parts+= if([int]$Session.TopUps -eq 0){'no RAM top-ups needed'}else{('{0} RAM top-up{1} ({2:N1} GB)' -f [int]$Session.TopUps,$(if([int]$Session.TopUps -eq 1){''}else{'s'}),[double]$Session.FreedGB)}
    if($null -ne $Session.MaxTempC){ $parts+=('hottest {0} °C' -f $Session.MaxTempC) }
    return ($parts -join '  •  ')
}

function Get-YumGameSessionAdvice {
    # Plain advice lines for a session (running or finished): anti-cheat, battery, graphics chip, heat. Laptop-aware.
    param($Session)
    $out=@()
    if($null -eq $Session){ return $out }
    $get={ param($n) try{ if($Session -is [System.Collections.IDictionary]){ $Session[$n] }else{ $Session.$n } }catch{ $null } }
    if([string](& $get 'Priority') -eq 'Blocked'){ $out+='Its anti-cheat does not let other programs raise its priority, so YUMRAM holds background programs back instead.' }
    if([bool](& $get 'OnBattery')){ $out+='It started on battery - laptops slow the processor and graphics down on battery. Plug in the charger for full speed.' }
    $gs=[string](& $get 'GpuState'); $gt=[string](& $get 'GpuText')
    if(-not $gs){ $g=& $get 'Gpu'; if($null -ne $g){ $gs=[string]$g.State; $gt=[string]$g.Text } }
    if($gs -in 'Bad','Auto','Unknown' -and $gt){ $out+=$gt }
    $t=& $get 'MaxTempC'
    if($null -ne $t){
        $hot=if([string](& $get 'Device') -eq 'Laptop'){95}else{90}
        if([double]$t -ge $hot){ $out+=$(if([string](& $get 'Device') -eq 'Laptop'){('It reached {0} °C. Clean the vents, raise the back of the laptop and keep it on a hard surface.' -f $t)}else{('It reached {0} °C. Check the CPU cooler and case fans, and clean the dust filters.' -f $t)}) }
    }
    # 5.28.7: what other players' shared results say about this game on PCs like this one.
    $cm=& $get 'Community'
    if($null -ne $cm){
        try{
            $low=[bool]$cm.RunsLow; $lap=([string](& $get 'Device') -eq 'Laptop'); $hotAll=if($lap){[bool]$cm.HotLaptops}else{[bool]$cm.HotDesktops}
            if($low){ $out+=('On other PCs with {0} GB of memory this game often runs low on memory ({1} PCs shared). YUMRAM frees memory as it starts; closing browser tabs before you play helps too.' -f [string]$cm.RamBand,[int]$cm.Pcs) }
            if($hotAll -and $null -eq $t){ $out+=$(if($lap){'Many laptops run very hot in this game. Plug in, raise the back of the laptop and keep the vents clear.'}else{'Many PCs run very hot in this game. Make sure the case fans and CPU cooler are clean.'}) }
        }catch{}
    }
    return $out
}

function Update-YumGameState {
    param([Parameter(Mandatory)]$Snapshot)
    try {
        if($Snapshot.Game.Detected){
            if(-not $script:Yum.GameWasRunning -or $script:Yum.LastGamePid -ne [int]$Snapshot.Game.ProcessId){
                $script:Yum.GameWasRunning=$true
                $script:Yum.LastGamePid=[int]$Snapshot.Game.ProcessId
                Write-YumLog ("Game detected: {0} PID {1}" -f $Snapshot.Game.ProcessName,$Snapshot.Game.ProcessId)
                if($null -ne $script:Yum.GameSession){ Stop-YumGameSession }
                Start-YumGameSession -Snapshot $Snapshot
                try{$gp=Get-Process -Id ([int]$Snapshot.Game.ProcessId) -ErrorAction Stop;[void](Set-YumGamePriority -Process $gp)}catch{}
                # 5.28.4 (#12): this runs AFTER the game started (post-start detection), so it is the normal light clean,
                # never a preparation - and none at all when Play with YUMRAM prepared memory for this launch already.
                if([bool]$script:Yum.Config.AutoCleanOnGameStart){
                    $prepAge=9999.0; try{ if($null -ne $script:Yum['LastGamePrepUtc']){ $prepAge=([datetime]::UtcNow-[datetime]$script:Yum['LastGamePrepUtc']).TotalSeconds } }catch{}
                    if($prepAge -lt 300){ Write-YumLog 'Game noticed after Play with YUMRAM prepared memory: no second clean.' }
                    else{ Write-YumLog 'Game noticed after it started (post-start detection): a light RAM clean, not a pre-launch preparation.'; [void](Request-YumCleanup -Force) }
                }
                # 5.28.7: other players' shared results say this game runs low on memory on PCs like this one - free
                # memory now (automatic care is on, or this would not run), once, unless that already happened above.
                elseif($null -ne $script:Yum.GameSession -and $null -ne $script:Yum.GameSession.Community -and [bool]$script:Yum.GameSession.Community.RunsLow){
                    $prepAge=9999.0; try{ if($null -ne $script:Yum['LastGamePrepUtc']){ $prepAge=([datetime]::UtcNow-[datetime]$script:Yum['LastGamePrepUtc']).TotalSeconds } }catch{}
                    if($prepAge -ge 300){ $cm=$script:Yum.GameSession.Community; Write-YumLog ('Shared results: {0} often runs low on memory on {1} GB PCs ({2} PCs) - a light RAM clean now.' -f $cm.Game,$cm.RamBand,$cm.Pcs); [void](Request-YumCleanup -Force) }
                }
            }
            Update-YumGameSession -Snapshot $Snapshot
        } else {
            if($script:Yum.GameWasRunning){Write-YumLog 'Game closed.'}
            if($null -ne $script:Yum.GameSession){ Stop-YumGameSession }
            $script:Yum.GameWasRunning=$false;$script:Yum.LastGamePid=0
        }
    } catch {Write-YumLogException -Context 'Game state update failed' -Exception $_.Exception}
}
