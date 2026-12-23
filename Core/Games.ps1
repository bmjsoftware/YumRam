# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
function Test-YumNameInList {
    param([string]$Name,[string[]]$List)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $clean = $Name -replace '\.exe$',''
    # A hand-edited list may say "game.exe"; it is the same program as "game".
    foreach ($item in @($List)) { if ($clean -ieq ([string]$item -replace '\.exe$','')) { return $true } }
    return $false
}

# 5.28.8: games are detected by the telemetry worker (Core\TelemetryWorker.ps1, Test-GameFolderPath and KnownGames).
# The older copy of that rule that lived here was no longer used and had fallen behind, so it was removed.

function Save-YumGamePriorityWas {
    # 5.29.3 (Q-019, QA): which priority the game had before YUMRAM raised it, so that it can be put back. In memory only.
    param($Process,[string]$Was,[string]$Set)
    try {
        if ($null -eq $script:Yum['GamePriorityWas']) { $script:Yum['GamePriorityWas'] = [hashtable]::Synchronized(@{}) }
        $all = $script:Yum['GamePriorityWas']; $started = ''; try { $started = [string]$Process.StartTime.Ticks } catch { }
        $old = $all[[int]$Process.Id]
        if ($null -ne $old -and [string]$old.Started -eq $started) { $old.Set = $Set; return }   # raised before: the first one counts
        $all[[int]$Process.Id] = @{ Started = $started; Was = $Was; Set = $Set }
    } catch { }
}
function Restore-YumGamePriority {
    # The games YUMRAM gave another priority get their own back: when "Detect games automatically" is switched off during a game,
    # or when another game takes over. Not when somebody changed it since, and never on another program with the same number.
    $all = $script:Yum['GamePriorityWas']; if ($null -eq $all) { return 0 }
    $n = 0
    foreach ($id in @($all.Keys)) {
        $r = $all[$id]; [void]$all.Remove($id)
        if ([string]$r.Was -eq [string]$r.Set) { continue }
        $p = $null
        try {
            $p = [Diagnostics.Process]::GetProcessById([int]$id); $started = ''; try { $started = [string]$p.StartTime.Ticks } catch { }
            if ($started -eq [string]$r.Started -and [string]$p.PriorityClass -eq [string]$r.Set) { $p.PriorityClass = [Diagnostics.ProcessPriorityClass]([string]$r.Was); $n++ }
        } catch { } finally { if ($null -ne $p) { $p.Dispose() } }
    }
    if ($n) { Write-YumLog ('Game priority put back as it was ({0}).' -f $n) }
    return $n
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
        $was = [string]$Process.PriorityClass
        $Process.PriorityClass = $priority
        Save-YumGamePriorityWas -Process $Process -Was $was -Set ([string]$priority)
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

function Test-YumGamePlaying {
    # A game runs and somebody plays it. 5.29.3: a game that is only open (not in front for 15 minutes, nothing full screen) is
    # left alone, but nothing waits for it any more. A small companion game on the desktop is open all day; until now new files
    # and programs weren't checked, and lists and updates waited, for as long as it was.
    try{ return (($null -ne $script:Yum.GameSession -or [bool]$script:Yum.GameWasRunning -or [bool]$script:Yum['QuietGameRunning']) -and -not [bool]$script:Yum['GameIdle']) }catch{ return $false }
}

function Set-YumGameIdle {
    # What the last look said about the running game; one log line per change, without the game's name.
    param([bool]$Idle)
    if([bool]$script:Yum['GameIdle'] -eq $Idle){ return }
    $script:Yum['GameIdle']=$Idle
    Write-YumLog $(if($Idle){ 'A game is open, but nobody has played it for 15 minutes: YUMRAM does its checks again and still leaves the game alone.' }else{ 'The game is being played again, or it was closed.' })
}

function Test-YumGameQuiet {
    # 5.27.5: $true while a game runs, so YUMRAM's own background jobs wait (weekly disk clean, ClamAV list updates
    # and download checks - one loads ~1 GB for half a minute - and the reachable-RAM estimate). GameQuietMode=false
    # turns this off.
    try{ if($script:Yum.Config.Contains('GameQuietMode') -and -not [bool]$script:Yum.Config.GameQuietMode){ return $false } }catch{}
    return (Test-YumGamePlaying)
}

$script:YumGuardWaitMinutes=60; $script:YumGuardBreakMinutes=5
function Test-YumGuardWait {
    # Guard waits while somebody plays, but not without end: after an hour it takes a break of 5 minutes, in which waiting files
    # and programs are checked, then it waits again. Until 5.29.2 they waited for as long as the game ran. -Now: tests.
    param([datetime]$Now=(Get-Date))
    $y=$script:Yum
    if(-not (Test-YumGameQuiet)){ $y['GuardQuietSince']=$null; $y['GuardBreakUntil']=$null; return $false }
    if($null -ne $y['GuardBreakUntil']){ if($Now -lt [datetime]$y['GuardBreakUntil']){ return $false }; $y['GuardBreakUntil']=$null; $y['GuardQuietSince']=$Now; return $true }
    if($null -eq $y['GuardQuietSince']){ $y['GuardQuietSince']=$Now; return $true }
    if(($Now-[datetime]$y['GuardQuietSince']).TotalMinutes -lt $script:YumGuardWaitMinutes){ return $true }
    $y['GuardBreakUntil']=$Now.AddMinutes($script:YumGuardBreakMinutes)
    Write-YumLog ('A game has been played for {0} minutes: Guard checks what has arrived since, then waits again.' -f $script:YumGuardWaitMinutes)
    return $false
}

# "This isn't a game" (5.29.3): programs the user took off the games. Kept in config.json on this PC as "name|place".
function Get-YumNotGames {
    $c=$script:Yum.Config; if(-not $c.Contains('NotGames')){ return }
    foreach($n in @($c['NotGames'])){ $s=[string]$n; $i=$s.IndexOf('|'); if($i -gt 0){ [pscustomobject]@{Name=$s.Substring(0,$i);Key=$s.Substring($i+1)} } }
}
function Test-YumNotGame {
    param([string]$Key='',[string]$Name='')
    foreach($n in @(Get-YumNotGames)){ if(($Key -and $n.Key -eq $Key) -or ($Name -and $n.Name -eq $Name)){ return $true } }
    return $false
}
function Add-YumNotGame {
    # From now on the program is treated like any other. Its running session ends and isn't kept, and sessions already saved under
    # its name aren't shared (Test-YumGameSessionShareable). A priority YUMRAM raised for it goes back to normal.
    param([string]$Name,[string]$Key)
    $Name=($Name -replace '[|\r\n]',' ').Trim(); if(-not $Name -or -not $Key){ return $false }
    if(-not (Test-YumNotGame -Key $Key)){ Update-YumConfigValue -Name 'NotGames' -Value ([string[]]@(@(Get-YumNotGames | Select-Object -Last 99 | ForEach-Object { $_.Name+'|'+$_.Key })+($Name+'|'+$Key))) }
    $s=$script:Yum.GameSession
    if($null -ne $s -and [string]$s.Name -eq $Name){
        if([string]$s['Priority'] -eq 'Raised'){ try{ $p=Get-Process -Id ([int]$s.ProcessId) -ErrorAction Stop; if([string]$p.PriorityClass -in 'AboveNormal','High'){ $p.PriorityClass=[Diagnostics.ProcessPriorityClass]::Normal } }catch{} }
        $script:Yum.GameSession=$null; Remove-YumRunningGame; $script:Yum.GameWasRunning=$false; $script:Yum.LastGamePid=0; $script:Yum['GameCandidate']=$null
    }
    Write-YumLog ('You said {0} is not a game: YUMRAM treats it like any other program from now on.' -f $Name)
    return $true
}
function Clear-YumNotGames {
    Update-YumConfigValue -Name 'NotGames' -Value ([string[]]@()); Write-YumLog 'Programs you said are not games count as games again.'
}
function Get-YumNotGamesText {
    $n=@(Get-YumNotGames | ForEach-Object { $_.Name } | Select-Object -Unique); if(-not $n.Count){ return '' }
    return ('Not games, because you said so: {0}.' -f ($n -join ', '))
}

# What the last look said about how the followed game is played. A look without these values (an older one) counts as played.
$script:YumGameFrontSeconds=25   # about half a minute in front (older time counts less)
function Test-YumGameReallyPlayed {
    # $true once the game has been in front for about half a minute. A companion that is only open never gets there.
    param($Snapshot)
    if($null -eq $Snapshot.Game.PSObject.Properties['FrontScore']){ return $true }
    return ([double]$Snapshot.Game.FrontScore -ge $script:YumGameFrontSeconds)
}
function Test-YumGameTakesOver {
    # Two games open: the other one becomes the game once it has been in front more than the present one lately - after a few
    # minutes of play, not after 30 seconds of looking at it.
    param($Snapshot,[int]$OldPid)
    $g=$Snapshot.Game; if($null -eq $g.PSObject.Properties['FrontScore'] -or $null -eq $g.PSObject.Properties['Scores']){ return $true }
    $old=0.0; $ids=@($g.Pids); $sc=@($g.Scores); for($i=0;$i -lt $ids.Count -and $i -lt $sc.Count;$i++){ if([int]$ids[$i] -eq $OldPid){ $old=[double]$sc[$i] } }
    return ([double]$g.FrontScore -gt $old)
}
function Update-YumGameOpenTime {
    # The time a game was open without anybody playing it (not in front for 15 minutes) doesn't count as played.
    param($Session,$Snapshot,[datetime]$Now)
    $g=$Snapshot.Game; if($null -eq $g.PSObject.Properties['FrontAt']){ return }
    $at=$g.FrontAt; $open=($null -eq $at -or ($Now-[datetime]$at).TotalMinutes -ge 15)
    if($open){ if($null -eq $Session['OnlyOpenFrom']){ $from=[datetime]$Session.Started; if($null -ne $at -and [datetime]$at -gt $from){ $from=[datetime]$at }; $Session['OnlyOpenFrom']=$from } }
    elseif($null -ne $Session['OnlyOpenFrom']){ $Session['OnlyOpenMinutes']=[double]$Session['OnlyOpenMinutes']+[math]::Max(0.0,([datetime]$at-[datetime]$Session['OnlyOpenFrom']).TotalMinutes); $Session['OnlyOpenFrom']=$null }
}
function Get-YumGameOpenNote {
    # The Overview's line for a game that is open but not (yet) played; '' while it is.
    param($Session,[datetime]$Now=(Get-Date))
    if($null -eq $Session){ return '' }
    if([bool]$script:Yum['GameIdle']){ return 'This game is open, but nobody has played it for 15 minutes. YUMRAM leaves it alone and does its checks as usual.' }
    if($Session.ContainsKey('Confirmed') -and -not [bool]$Session['Confirmed'] -and ($Now-[datetime]$Session.Started).TotalSeconds -ge 45){ return 'This game is open. YUMRAM leaves it alone and counts it as played once it has been in front for about half a minute.' }
    return ''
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
        $s=$script:Yum.GameSession; if([bool]$script:Yum['GameIdle']){ $s=$null }   # only open, nobody plays: the normal goal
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


function Get-YumGpuList {
    # 5.28.9 (CEO, I1): the PC's graphics chips (no remote / virtual / mirror ones): Name and dedicated memory in bytes.
    # Win32_VideoController.AdapterRAM stops at 4 GB, so the driver's own HardwareInformation.qwMemorySize is used when
    # it is there (the display class key whose DriverDesc is that name). Read-only.
    $list=@()
    try{
        $mem=@{}
        try{
            foreach($k in @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction Stop | Where-Object { $_.PSChildName -match '^\d{4}$' })){
                try{ $p=Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction Stop; $d=[string]$p.DriverDesc; $q=$p.'HardwareInformation.qwMemorySize'; if($d -and $null -ne $q){ $mem[$d]=[double]$q } }catch{}
            }
        }catch{}
        foreach($v in @(Get-CimInstance Win32_VideoController -ErrorAction Stop)){
            $n=[string]$v.Name; if(-not $n -or $n -match '(?i)basic display|remote|virtual|parsec|meta|idd|mirror'){ continue }
            $b=0.0; if($mem.ContainsKey($n)){ $b=[double]$mem[$n] }elseif($null -ne $v.AdapterRAM){ $b=[double][uint32]$v.AdapterRAM }
            $list+=[pscustomobject]@{Name=$n;MemoryBytes=$b}
        }
    }catch{}
    return $list
}

function Select-YumFastGpu {
    # 5.28.9 (CEO, I1 - QA's rule, one rule for the Game page and shared results): the graphics chip games should run
    # on. NVIDIA first; then AMD only for a Radeon RX or Radeon Pro; then Intel Arc (A / B series). "AMD Radeon(TM)
    # Graphics", "Radeon Vega", "Radeon 780M Graphics" and Intel UHD / Iris are built into the processor and never count.
    # Ties: the most dedicated memory. $null when there is no such chip. Pure (tests use it): @{Name;MemoryBytes}.
    param([object[]]$Gpus)
    $rank={ param([string]$n)
        if($n -match '(?i)nvidia|geforce|quadro|\brtx\b|\bgtx\b'){ return 1 }
        if($n -match '(?i)radeon(\(tm\))?\s+(rx|pro)\b'){ return 2 }
        if($n -match '(?i)\barc(\(tm\))?\s*[ab]\d'){ return 3 }
        return 0 }
    $c=@($Gpus | Where-Object { $null -ne $_ -and [string]$_.Name } | ForEach-Object { [pscustomobject]@{G=$_;R=[int](& $rank ([string]$_.Name));M=$(try{[double]$_.MemoryBytes}catch{0.0})} } | Where-Object { $_.R -gt 0 } | Sort-Object @{Expression={$_.R}},@{Expression={$_.M};Descending=$true})
    if(-not $c.Count){ return $null }
    return $c[0].G
}

function Get-YumGameGpuCheck {
    # On PCs with two graphics chips (a laptop's built-in one plus NVIDIA/AMD), Windows decides per app which one a
    # game uses. GpuPreference=2 in HKCU\Software\Microsoft\DirectX\UserGpuPreferences (what Settings > Display >
    # Graphics writes) means "High performance". Returns $null when there is nothing to say.
    param([string]$ExePath,[object[]]$Gpus=$null)
    try{
        if($null -eq $Gpus){ $Gpus=@(Get-YumGpuList) }
        $gpus=@($Gpus)
        $fastGpu=Select-YumFastGpu -Gpus $gpus   # 5.28.9 (I1): the same rule as shared game results
        if($gpus.Count -lt 2 -or $null -eq $fastGpu){ return $null }
        $fastName=[string]$fastGpu.Name
        if([string]::IsNullOrWhiteSpace($ExePath)){ return [pscustomobject]@{State='Unknown';Gpu=$fastName;Path='';Text=('This PC has two graphics chips. Check in Settings > Display > Graphics that the game uses the {0}.' -f $fastName)} }
        $pref=$null; try{ $pref=[string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -Name $ExePath -ErrorAction Stop).$ExePath }catch{}
        if($pref -match 'GpuPreference=2;'){ return [pscustomobject]@{State='Good';Gpu=$fastName;Path=$ExePath;Text=('Runs on the {0} (High performance).' -f $fastName)} }
        if($pref -match 'GpuPreference=1;'){ return [pscustomobject]@{State='Bad';Gpu=$fastName;Path=$ExePath;Text=('Set to Power saving - it runs on the slower built-in graphics, not the {0}.' -f $fastName)} }
        return [pscustomobject]@{State='Auto';Gpu=$fastName;Path=$ExePath;Text=('Windows picks the graphics chip itself. Choosing the {0} asks Windows to run it there, not on the slower built-in one.' -f $fastName)}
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
    # 5.28.9 (CEO, I6): -Name = the game's shown name (Get-YumGameShownName); -Now: tests.
    param([Parameter(Mandatory)]$Snapshot,[string]$Name='',[datetime]$Now=(Get-Date))
    $avail=0.0; try{ $avail=[double]$Snapshot.Memory.AvailableGB }catch{}
    if(-not $Name){ $Name=[string]$Snapshot.Game.ProcessName }
    $s=[hashtable]::Synchronized(@{
        Name=$Name; ProcessId=[int]$Snapshot.Game.ProcessId; Started=$Now; CleanChecked=$false
        UserGoalGB=[double]$script:Yum.Config.MinimumAvailableGB; GoalGB=$null; GoalMeasured=$false
        StartAvailableGB=$avail; MinAvailableGB=$avail; Samples=0; CpuSum=0.0; CpuMax=0.0; GpuMax=0.0; GpuSamples=0; MaxTempC=$null
        TopUps=0; FreedGB=0.0; LastTopUp=[datetime]::MinValue; Priority=''; Device=''; OnBattery=$false; Gpu=$null; NextSample=(Get-Date).AddSeconds(5); Checked=$false; CheckTries=0; CheckAfter=[datetime]::MinValue; CheckError=''
        Community=$null; PowerMode=''; VramPeakPct=$null; CommitPeakPct=$null })
    $script:Yum.GameSession=$s
    # 5.28.7: what other players' shared results say about this game on PCs with as much memory as this one.
    try{ $tot=0.0; try{ $tot=[double]$Snapshot.Memory.TotalGB }catch{}; $s.Community=Get-YumCommunityGameInfo -Game ([string]$s.Name) -TotalGB $tot }catch{}
}

function Get-YumInstalledRamGB {
    # 5.28.9 (CEO, I3): the memory INSTALLED in the PC (the sum of its memory modules, Win32_PhysicalMemory), in whole GB:
    # a 16 GB laptop is 16, not the 15.4 GB Windows can use after the built-in graphics takes its share. When the modules
    # cannot be read: the usable amount, rounded. 0 = not known. -Modules / -Visible: stand-ins for tests (bytes).
    # 5.28.9 (G1): the automatic memory goal uses it too - this PC's answer is read once per run ($script:YumInstalledRamGB).
    param([object]$Modules=$null,[object]$Visible=$null)
    if($null -eq $Modules -and $null -eq $Visible){
        if($null -ne $script:YumInstalledRamGB){ return $script:YumInstalledRamGB }
        $script:YumInstalledRamGB=Get-YumInstalledRamGB -Modules $null -Visible 0
        if($script:YumInstalledRamGB -le 0){ $script:YumInstalledRamGB=Get-YumInstalledRamGB -Modules @() -Visible $null }
        return $script:YumInstalledRamGB
    }
    try{
        if($null -eq $Modules){ $Modules=@(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop | ForEach-Object { [double]$_.Capacity }) }
        $sum=0.0; foreach($m in @($Modules)){ $sum+=[double]$m }
        if($sum -gt 0){ return [int][math]::Round($sum/1GB,0) }
    }catch{}
    try{
        if($null -eq $Visible){ $Visible=[double](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory }
        if([double]$Visible -gt 0){ return [int][math]::Round([double]$Visible/1GB,0) }
    }catch{}
    return 0
}
$script:YumInstalledRamGB=$null

function Get-YumPowerModeName {
    # 5.28.9 (CEO, I4): Windows' power mode (Settings > System > Power), only as one of its fixed names: Best performance /
    # Balanced / Best power efficiency, else Unknown. Never a power plan's own name. One registry read. -Read: tests.
    param([bool]$OnBattery=$false,[scriptblock]$Read=$null)
    try{
        if($null -eq $Read){ $Read={ param($n) [string](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -Name $n -ErrorAction Stop).$n } }
        $g=([string](& $Read $(if($OnBattery){'ActiveOverlayDcPowerScheme'}else{'ActiveOverlayAcPowerScheme'}))).Trim().ToLowerInvariant()
        switch($g){
            'ded574b5-45a0-4f42-8737-46345c09c238' { return 'Best performance' }
            '00000000-0000-0000-0000-000000000000' { return 'Balanced' }
            '961cc777-2547-4f9d-8174-7d86181b8a7a' { return 'Best power efficiency' }
            '3af9b8d9-7c97-431d-ad78-34a8bfea439f' { return 'Best power efficiency' }   # Windows 10's "Better battery"
        }
    }catch{}
    return 'Unknown'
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
    # only when 3 or more different PCs agree and the weekly file is used (Test-YumUseSharedResults). $null otherwise.
    # RunsLow: free memory usually drops under 1.5 GB or needs 2+ top-ups an hour. HotLaptops/HotDesktops: most of them
    # reached 95 / 90 C. No network here: the file is downloaded by Update-YumCommunityKnowledge.
    param([string]$Game,[double]$TotalGB,[int]$MinPcs=3,$Doc=$null)
    try{
        if([string]::IsNullOrWhiteSpace($Game)){ return $null }
        $use=$true; try{ $use=[bool](Test-YumUseSharedResults) }catch{}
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
        $band=Get-YumRamBand -TotalGB $TotalGB; $key=Get-YumGameKey $Game   # 5.28.9 (I2): any name the game was shared under
        $row=@($Doc.Games | Where-Object { $null -ne $_ -and (Get-YumGameKey ([string]$_.Game)) -eq $key -and [string]$_.RamBand -eq $band -and [int]$_.Pcs -ge $MinPcs }) | Select-Object -First 1
        if($null -eq $row){ return $null }
        return [pscustomobject]@{Game=[string]$row.Game;RamBand=$band;Pcs=[int]$row.Pcs
            RunsLow=([double]$row.LowFreeGB -lt 1.5 -or [double]$row.TopUpsPerHour -ge 2)
            HotLaptops=([double]$row.HotLaptopShare -ge 0.5); HotDesktops=([double]$row.HotDesktopShare -ge 0.5)}
    }catch{ return $null }
}

function Update-YumGameSession {
    # Called about once a second by the controller while the game runs; does real work every ~5-15 s.
    # -CareOff (Q-019): Automatic care is off, so there is no memory goal to measure for this game.
    param([Parameter(Mandatory)]$Snapshot,[switch]$CareOff)
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    $now=Get-Date
    try{
        if(-not [bool]$s.Checked -and ($now-[datetime]$s.Started).TotalSeconds -ge 3 -and $now -ge [datetime]$s.CheckAfter){
            # One-time checks a few seconds in (CIM / registry, ~0.2 s, off the UI thread).
            # 5.28.9: done only when they worked. A failure is tried once more 30 s later, then left for this game, with one
            # log line either way (5.28.8 marked them done first, so one failing command silently skipped them all).
            $s.CheckTries=[int]$s.CheckTries+1
            try{
                $s.Device=Get-YumDeviceKind
                if($s.Device -eq 'Laptop'){ $s.OnBattery=Get-YumOnBattery }
                $s.Gpu=Get-YumGameGpuCheck -ExePath (Get-YumGameExePath -ProcessId ([int]$s.ProcessId))
                $s.PowerMode=Get-YumPowerModeName -OnBattery ([bool]$s.OnBattery)   # 5.28.9 (I4)
                $s.Checked=$true
                if([int]$s.CheckTries -gt 1){ try{ Write-YumLog ('Game checks for {0} worked on the second try (first try: {1}).' -f $s.Name,[string]$s.CheckError) }catch{} }
            }catch{
                $s.CheckError=$_.Exception.Message
                if([int]$s.CheckTries -ge 2){ $s.Checked=$true; try{ Write-YumLogException ('Game checks for {0} failed twice; left for this game' -f $s.Name) $_.Exception }catch{} }
                else{ $s.CheckAfter=$now.AddSeconds(30) }
            }
        }
        if($now -lt [datetime]$s.NextSample -or $null -ne $s['OnlyOpenFrom']){ return }   # nobody plays: these readings say nothing about the game
        $s.NextSample=$now.AddSeconds(10)
        $avail=[double]$Snapshot.Memory.AvailableGB
        $s.Samples=[int]$s.Samples+1
        $cpu=0.0; try{ $cpu=[double]$Snapshot.CPU }catch{}; $s.CpuSum=[double]$s.CpuSum+$cpu; if($cpu -gt [double]$s.CpuMax){ $s.CpuMax=$cpu }
        # 5.28.6 (GitHub #40): the graphics reading is only taken while it is wanted (Overview on screen, or a game running -
        # UI\MainWindow.ps1), so an older one could be left from before the game. Only readings taken during the game count.
        try{ $lg=$null; if($null -ne $script:Yum.TelemetryCache){ $lg=$script:Yum.TelemetryCache['LastGpu'] }; if($null -ne $lg -and [datetime]$lg -gt [datetime]$s.Started){ $g=[double]$Snapshot.GPU3D; $s.GpuSamples=[int]$s.GpuSamples+1; if($g -gt [double]$s.GpuMax){ $s.GpuMax=$g }
            # 5.28.9 (CEO, I4): the graphics memory in use, from the reading the live sampler already took (no new reading).
            try{ $lv=$script:Yum['LiveSampler'].Shared['Gpu']; if($null -ne $lv -and $null -ne $lv.Main -and $null -ne $lv.Main.VramUsedGB -and [double]$lv.Main.VramTotalGB -gt 0){ $vp=[math]::Min(100.0,100.0*[double]$lv.Main.VramUsedGB/[double]$lv.Main.VramTotalGB); if($null -eq $s.VramPeakPct -or $vp -gt [double]$s.VramPeakPct){ $s.VramPeakPct=$vp } } }catch{} } }catch{}
        # 5.28.9 (CEO, I4): committed memory (RAM + page file) in %, one GlobalMemoryStatusEx call per sample, no admin.
        try{ $cp=Get-YumCommitPercent; if($null -ne $cp -and ($null -eq $s.CommitPeakPct -or $cp -gt [double]$s.CommitPeakPct)){ $s.CommitPeakPct=$cp } }catch{}
        if($avail -lt [double]$s.MinAvailableGB){ $s.MinAvailableGB=$avail }
        if(([int]$s.Samples % 3) -eq 1){ $t=Get-YumCpuZoneTempC; if($null -ne $t -and ($null -eq $s.MaxTempC -or $t -gt [double]$s.MaxTempC)){ $s.MaxTempC=$t } }
        $floor=Get-YumGameFloorGB; $user=[double]$script:Yum.Config.MinimumAvailableGB; $s.UserGoalGB=$user
        $reach=[math]::Round($avail-0.25,1)
        if($CareOff){ $s.GoalGB=$null; $s.GoalMeasured=$false }   # measured again when Automatic care is turned on
        elseif(-not [bool]$s.GoalMeasured -and ($now-[datetime]$s.Started).TotalSeconds -ge 25){
            $s.GoalGB=[math]::Max($floor,[math]::Min($user,$reach)); $s.GoalMeasured=$true
            Write-YumLog ("Game goal for {0}: {1:N1} GB free (normal goal {2:N1} GB; measured {3:N1} GB with the game running)." -f $s.Name,[double]$s.GoalGB,$user,$avail)
        } elseif([bool]$s.GoalMeasured -and $reach -gt ([double]$s.GoalGB+0.5)){
            $s.GoalGB=[math]::Min($user,$reach)   # the game gave memory back: aim higher again
        }
    }catch{ try{ Write-YumLogException 'Game session update failed' $_.Exception }catch{} }
}

function Get-YumCommitPercent {
    # Committed memory (RAM + page file) in use, in % - the same figure as Diagnostics' "Committed memory". $null when
    # it cannot be read. Cheap: one kernel32 call.
    try{
        if(-not ('YumCommitNative' -as [type])){
            Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class YumCommitNative {
    [StructLayout(LayoutKind.Sequential)] struct MEMEX { public uint Len, Load; public ulong TotalPhys, AvailPhys, TotalPage, AvailPage, TotalVirt, AvailVirt, AvailExt; }
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MEMEX m);
    public static double Percent() { var m = new MEMEX(); m.Len = (uint)Marshal.SizeOf(typeof(MEMEX)); if (!GlobalMemoryStatusEx(ref m) || m.TotalPage == 0) return -1; return 100.0 * (m.TotalPage - m.AvailPage) / m.TotalPage; }
}
"@ -ErrorAction Stop
        }
        $v=[YumCommitNative]::Percent(); if($v -lt 0){ return $null }; return [math]::Round($v,1)
    }catch{ return $null }
}

function Add-YumGameSessionTopUp {
    param($Result)
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    try{ $s.LastTopUp=Get-Date; $s.TopUps=[int]$s.TopUps+1; $s.FreedGB=[double]$s.FreedGB+[math]::Max(0.0,[double]$Result.AvailableImprovementGB) }catch{}
}

function Get-YumGameSessionPath { Join-Path $script:Yum.ConfigDirectory 'game-sessions.json' }

function New-YumGameSessionRecord {
    # What is kept of a game session: used when the game closes, and once a minute while it runs (Save-YumRunningGame).
    param([Parameter(Mandatory)]$Session)
    $s=$Session
    # the session ends when the game was last seen, not after the 10 s wait for "Game closed"
    $end=Get-Date; try{ if($null -ne $s['LastSeen']){ $end=[datetime]$s['LastSeen'] } }catch{}
    $open=0.0; try{ $open=[double]$s['OnlyOpenMinutes']; if($null -ne $s['OnlyOpenFrom']){ $open+=[math]::Max(0.0,($end-[datetime]$s['OnlyOpenFrom']).TotalMinutes) } }catch{}
    $mins=[math]::Round([math]::Max(0.0,($end-[datetime]$s.Started).TotalMinutes-$open),1)   # 5.29.3: only while it was played
    $gpuState=''; $gpuText=''; $gpuPath=''; try{ if($null -ne $s.Gpu){ $gpuState=[string]$s.Gpu.State; $gpuText=[string]$s.Gpu.Text; $gpuPath=[string]$s.Gpu.Path } }catch{}
    # 5.28.7: the CPU care level in use, so shared game results can tell which level suits which game and PC.
    $care='Balanced'; try{ $c=$script:Yum.Config; if($c.Contains('CpuBalanceEnabled') -and -not [bool]$c['CpuBalanceEnabled']){ $care='Off' }elseif($c.Contains('CpuCareLevel') -and [string]$c['CpuCareLevel'] -in 'Gentle','Balanced','Strong'){ $care=[string]$c['CpuCareLevel'] } }catch{}
    return [pscustomobject]@{
        Name=[string]$s.Name; Started=([datetime]$s.Started).ToString('o'); Minutes=$mins
        UserGoalGB=[double]$s.UserGoalGB; GameGoalGB=$(if($null -ne $s.GoalGB){[double]$s.GoalGB}else{$null})
        StartAvailableGB=[math]::Round([double]$s.StartAvailableGB,2); MinAvailableGB=[math]::Round([double]$s.MinAvailableGB,2)
        TopUps=[int]$s.TopUps; FreedGB=[math]::Round([double]$s.FreedGB,2)
        CpuAvg=$(if([int]$s.Samples -gt 0){[math]::Round([double]$s.CpuSum/[int]$s.Samples,0)}else{$null}); CpuMax=$(if([int]$s.Samples -gt 0){[math]::Round([double]$s.CpuMax,0)}else{$null}); GpuMax=$(if([int]$s.GpuSamples -gt 0){[math]::Round([double]$s.GpuMax,0)}else{$null})
        PowerMode=[string]$s['PowerMode']; VramPeakPct=$(if($null -ne $s['VramPeakPct']){[math]::Round([double]$s['VramPeakPct'],1)}else{$null}); CommitPeakPct=$(if($null -ne $s['CommitPeakPct']){[math]::Round([double]$s['CommitPeakPct'],1)}else{$null})
        MaxTempC=$s.MaxTempC; Priority=[string]$s.Priority; Device=[string]$s.Device; OnBattery=[bool]$s.OnBattery
        GpuState=$gpuState; GpuText=$gpuText; GpuPath=$gpuPath; CareLevel=$care; Local=[bool]$s['Local']; CareOff=[bool]$s['CareOff']
        Community=$(if($null -ne $s.Community){ $s.Community }else{ $null }) }
}

function Add-YumGameSessionRecord {
    # Adds one record to the saved sessions (the last 20, from 1 minute on) and tells the window that something is there to
    # share. -NotLast: a session from before YUMRAM was started is not "the game just played".
    param([Parameter(Mandatory)]$Record,[switch]$NotLast)
    # Q-019: one lock with Remove-YumGameSessions - without it, a list read just before the person deleted the saved
    # sessions was written back afterwards, with the old ones in it.
    [System.Threading.Monitor]::Enter($script:Yum.GameSessionLock)
    try{
        if(-not $NotLast){ $script:Yum.GameSessionLast=$Record }
        if([double]$Record.Minutes -ge 1){
            $path=Get-YumGameSessionPath; $list=@()
            if(Test-Path -LiteralPath $path){ try{ $list=@(Read-YumJsonList -Path $path) }catch{ $list=@() } }
            $list=@(@($list | Where-Object { $null -ne $_ -and [string]$_.Started -ne [string]$Record.Started })+@($Record) | Select-Object -Last 20)
            $tmp="$path.tmp"; ConvertTo-Json -InputObject @($list) -Depth 4 | Set-Content -LiteralPath $tmp -Encoding UTF8; Move-Item -LiteralPath $tmp -Destination $path -Force
            # 5.28.7: the window shares these (opted in) or asks once, after a few games (UI\CommunityDialog.ps1).
            try{ $script:Yum['CommunityGamesPending']=$true }catch{}
        }
        $run=Get-YumRunningGamePath; if(Test-Path -LiteralPath $run){ Remove-Item -LiteralPath $run -Force -ErrorAction SilentlyContinue }
    }finally{ [System.Threading.Monitor]::Exit($script:Yum.GameSessionLock) }
}

function Get-YumRunningGamePath { Join-Path $script:Yum.ConfigDirectory 'game-session-running.json' }

function Save-YumRunningGame {
    # 5.29.3 (Q-014): the game being played, written down once a minute, in case YUMRAM or the PC is closed before the game.
    # Before, such a session was lost without a word. The same record as at the end, on this PC only; it goes away when the
    # game closes, with "Delete saved game sessions", and when detecting games is turned off. -Now: tests.
    param([datetime]$Now=(Get-Date))
    $s=$script:Yum.GameSession
    if($null -eq $s -or -not [bool]$s['Confirmed'] -or -not (Test-YumGameDetectionOn)){ return $false }
    if($null -ne $s['NextKeep'] -and $Now -lt [datetime]$s['NextKeep']){ return $false }
    $s['NextKeep']=$Now.AddMinutes(1)
    try{
        $r=New-YumGameSessionRecord -Session $s; if([double]$r.Minutes -lt 1){ return $false }
        $path=Get-YumRunningGamePath
        [System.Threading.Monitor]::Enter($script:Yum.GameSessionLock)
        try{ ConvertTo-Json -InputObject $r -Depth 4 | Set-Content -LiteralPath "$path.tmp" -Encoding UTF8; Move-Item -LiteralPath "$path.tmp" -Destination $path -Force }finally{ [System.Threading.Monitor]::Exit($script:Yum.GameSessionLock) }
        return $true
    }catch{ return $false }
}

function Remove-YumRunningGame {
    foreach($p in (Get-YumRunningGamePath),((Get-YumRunningGamePath)+'.tmp')){ try{ if(Test-Path -LiteralPath $p){ Remove-Item -LiteralPath $p -Force -ErrorAction Stop } }catch{} }
}

function Restore-YumRunningGame {
    # Once, when YUMRAM starts: a game that was still running when YUMRAM or the PC closed becomes a saved session (up to a
    # minute of its end can be missing). With "Detect games automatically" off nothing is kept. Returns $true when one was saved.
    $path=Get-YumRunningGamePath
    if(-not (Test-Path -LiteralPath $path)){ return $false }
    try{
        if(-not (Test-YumGameDetectionOn)){ Remove-YumRunningGame; return $false }
        $r=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if($null -eq $r -or [string]::IsNullOrWhiteSpace([string]$r.Name) -or [double]$r.Minutes -lt 1){ Remove-YumRunningGame; return $false }
        [void][datetime]::Parse([string]$r.Started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
        Add-YumGameSessionRecord -Record $r -NotLast
        Write-YumLog ('Game session from before YUMRAM was closed is saved: {0}, {1} min.' -f $r.Name,$r.Minutes)
        return $true
    }catch{ Remove-YumRunningGame; try{ Write-YumLogException -Context 'The game session from before YUMRAM was closed could not be read' -Exception $_.Exception }catch{}; return $false }
}

function Stop-YumGameSession {
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    $script:Yum.GameSession=$null
    if(-not (Test-YumGameDetectionOn)){ Remove-YumRunningGame; return }   # Q-019 (CEO): switched off during the game - nothing of it is kept
    # 5.28.9 (CEO, #78): a game that ran under 30 s is not a session - nothing is kept (Update-YumGameState confirms it).
    if($s.ContainsKey('Confirmed') -and -not [bool]$s['Confirmed']){ return }
    try{
        $r=New-YumGameSessionRecord -Session $s; $mins=[double]$r.Minutes
        Add-YumGameSessionRecord -Record $r
        Write-YumLog ("Game session: {0}, {1} min, {2} top-ups freed {3:N2} GB, lowest free {4:N1} GB, hottest {5}." -f $r.Name,$mins,$r.TopUps,$r.FreedGB,$r.MinAvailableGB,$(if($null -ne $r.MaxTempC){"$($r.MaxTempC) °C"}else{'n/a'}))
    }catch{ try{ Write-YumLogException 'Game session report failed' $_.Exception }catch{} }
}

function Get-YumSavedGameSessionCount {
    # How many game sessions are kept on this PC (game-sessions.json); -1 when the file is there but cannot be read.
    [System.Threading.Monitor]::Enter($script:Yum.GameSessionLock)
    try{ $p=Get-YumGameSessionPath; if(-not (Test-Path -LiteralPath $p)){ return 0 }; return @(Read-YumJsonList -Path $p).Count }
    catch{ return -1 }
    finally{ [System.Threading.Monitor]::Exit($script:Yum.GameSessionLock) }
}

function Remove-YumGameSessions {
    # Q-019 (CEO): "Delete saved game sessions" in Settings. Deletes the saved sessions and the last-game report on this PC;
    # those not shared yet are gone with them, so they are never sent. A game that is running lives in memory: it goes on
    # and is saved as a new session when it ends. Results already shared, per-game settings, the "Measure games" results
    # and the log stay (Get-YumDeleteGameSessionsText says so). Returns Success / Count / Reason.
    $count=0
    [System.Threading.Monitor]::Enter($script:Yum.GameSessionLock)
    try{
        $path=Get-YumGameSessionPath
        if(Test-Path -LiteralPath $path){ try{ $count=@(Read-YumJsonList -Path $path).Count }catch{ $count=0 } }
        foreach($p in $path,"$path.tmp",(Get-YumRunningGamePath),((Get-YumRunningGamePath)+'.tmp')){ if(Test-Path -LiteralPath $p){ Remove-Item -LiteralPath $p -Force -ErrorAction Stop } }
        $script:Yum.GameSessionLast=$null
        $script:Yum['GameSessionsDeleted']=[int]$script:Yum['GameSessionsDeleted']+1   # a send that has read the old list stops (UI\CommunityDialog.ps1)
        $script:Yum['CommunityGamesPending']=$false
    }catch{
        try{ Write-YumLogException -Context 'Saved game sessions could not be deleted' -Exception $_.Exception }catch{}
        return [pscustomobject]@{Success=$false;Count=0;Reason=[string]$_.Exception.Message}
    }finally{ [System.Threading.Monitor]::Exit($script:Yum.GameSessionLock) }
    try{ Write-YumLog ('Saved game sessions deleted from this PC ({0}).' -f $count) }catch{}
    return [pscustomobject]@{Success=$true;Count=$count;Reason=''}
}

function Get-YumDeleteGameSessionsText {
    # The question before Remove-YumGameSessions: what goes and what stays. -Running: a game runs right now.
    param([bool]$Running=$false)
    $t=@('Sessions that haven''t been shared yet will then never be shared.','Results you already shared stay with us. Your game settings, your "Measure games" results and YUMRAM''s log on this PC stay too. The log can still name games you played.')
    if($Running){ $t+='The game you are playing now goes on. It is saved as a new session when it ends.' }
    return ($t -join "`n`n")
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
    try{ $last=$script:Yum.GameSessionLast; if($null -ne $last){ return $last } }catch{}
    [System.Threading.Monitor]::Enter($script:Yum.GameSessionLock)
    try{ $path=Get-YumGameSessionPath; if(Test-Path -LiteralPath $path){ $l=@(Read-YumJsonList -Path $path); if($l.Count){ $script:Yum.GameSessionLast=$l[-1]; return $l[-1] } } }catch{}
    finally{ [System.Threading.Monitor]::Exit($script:Yum.GameSessionLock) }
    return $null
}

function Format-YumGameSessionLine {
    # One line for the Overview, e.g. "Helldivers2 · 48 min · 2 top-ups (0.6 GB) · hottest 91 °C".
    param($Session)
    if($null -eq $Session){ return '' }
    $parts=@([string]$Session.Name, ('{0:N0} min' -f [double]$Session.Minutes))
    $careOff=$false; try{ if($null -ne $Session.PSObject.Properties['CareOff']){ $careOff=[bool]$Session.CareOff } }catch{}   # Q-019
    $parts+= if($careOff){'Automatic care was off'}elseif([int]$Session.TopUps -eq 0){'no RAM top-ups needed'}else{('{0} RAM top-up{1} ({2:N1} GB)' -f [int]$Session.TopUps,$(if([int]$Session.TopUps -eq 1){''}else{'s'}),[double]$Session.FreedGB)}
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

function Get-YumGameKey {
    # 5.28.9 (CEO, I2/I5/I6): one key per game, whatever name it was seen under: an Unreal game's starter and its
    # "-Win64-Shipping" program, the install folder's title ("Lightyear Frontier") and older shared rows' process names.
    # Lower case, letters and digits only, "-Win64/WinGDK-Shipping" dropped; projects whose program has another name
    # than the game are mapped (FarMech = Lightyear Frontier, Marvel = Marvel Rivals). Pure (tests use it).
    param([string]$Name)
    $n=([string]$Name).Trim().ToLowerInvariant() -replace '\.exe$','' -replace '_(be|eac)$','' -replace '-(win64|win32|wingdk)-(shipping|test)$','' -replace '[^a-z0-9]',''
    $alias=@{ farmech='lightyearfrontier'; marvel='marvelrivals' }
    if($alias.ContainsKey($n)){ return [string]$alias[$n] }
    return $n
}

# 5.28.9 (CEO, I2): games whose program names are not the name people know (Get-YumGameKey's key -> the title).
$script:YumKnownGameTitles=@{ lightyearfrontier='Lightyear Frontier'; marvelrivals='Marvel Rivals' }

# 5.28.9 (CEO, #78 privacy MUST): YUMRAM's own list of games it knows - Config\default-config.json's KnownGames plus the
# 5.28.8 additions (Core\Config.ps1). Fixed in the code: a name someone adds to their own KnownGames list is detected
# as a game but never makes it shared. Tests\GameSwitchTest.ps1 checks the default config's list is all in here.
$script:YumShippedKnownGames=@('cs2','csgo','valorant','VALORANT-Win64-Shipping','FortniteClient-Win64-Shipping','RocketLeague','r5apex','Apex','eldenring','Cyberpunk2077','Starfield','Fallout4','Fallout76','SkyrimSE','witcher3','helldivers2','bg3','HogwartsLegacy','palworld','javaw','Minecraft.Windows','GTA5','FiveM','RobloxPlayerBeta','Overwatch','OverwatchLauncher','DiabloIV','Destiny2','Warframe','TslGame','PUBG','cod','GenshinImpact','YuanShen','StarRail','ZenlessZoneZero','League of Legends','dota2','Marvel-Win64-Shipping','RustClient','PathOfExile','PathOfExileSteam','PathOfExile_x64','PathOfExile_x64Steam','FC25','FC26','RDR2','GTA5_Enhanced')
$script:YumShippedKnownGameKeys=$null

function Test-YumKnownGameName {
    # 5.28.9 (CEO, #78): $true when a program or game name is one YUMRAM itself knows ($script:YumShippedKnownGames, or a
    # game with a name of YUMRAM's own in $script:YumKnownGameTitles), compared by game key. Pure.
    param([string]$Name)
    $k=Get-YumGameKey $Name; if(-not $k){ return $false }
    if($script:YumKnownGameTitles.ContainsKey($k)){ return $true }
    if($null -eq $script:YumShippedKnownGameKeys){
        $set=New-Object 'System.Collections.Generic.HashSet[string]'
        foreach($g in $script:YumShippedKnownGames){ $gk=Get-YumGameKey $g; if($gk){ [void]$set.Add($gk) } }
        $script:YumShippedKnownGameKeys=$set
    }
    return $script:YumShippedKnownGameKeys.Contains($k)
}

function Get-YumGameShownName {
    # The name a game session is saved and shared under: the install folder's title when known ("Lightyear Frontier"),
    # else the program's name without ".exe"; FarMech-Win64-Shipping is "Lightyear Frontier" either way. Pure.
    param([string]$ProcessName,[string]$Title='')
    $key=Get-YumGameKey $ProcessName
    if($script:YumKnownGameTitles.ContainsKey($key)){ return [string]$script:YumKnownGameTitles[$key] }
    if(-not [string]::IsNullOrWhiteSpace($Title)){ return $Title.Trim() }
    # 5.28.9 (CEO, #78): without the Unreal / anti-cheat endings (TslGame_BE -> TslGame), like Get-YumGameKey.
    $n=(([string]$ProcessName) -replace '(?i)\.exe$','' -replace '(?i)_(be|eac)$','' -replace '(?i)-(win64|win32|wingdk)-(shipping|test)$','')
    if([string]::IsNullOrWhiteSpace($n)){ $n=(([string]$ProcessName) -replace '(?i)\.exe$','') }
    return $n
}

function Get-YumPersonalWords {
    # 5.28.9 (CEO, #78): the Windows user name and PC name in parts of 3+ letters or digits ("Jane.Smith" -> jane, smith),
    # without words every PC has (desktop, user...). No game name with one of them in it is ever shared. -Names: tests.
    param([string[]]$Names=$null)
    if($null -eq $Names){ $leaf=''; try{ $leaf=Split-Path -Leaf ([string]$env:USERPROFILE) }catch{}; $Names=@([string]$env:USERNAME,[string]$env:COMPUTERNAME,$leaf) }
    $skip=@('desktop','laptop','user','users','admin','administrator','owner','home','win','windows','computer','default','public','guest')
    return @(@($Names) | ForEach-Object { ([string]$_).ToLowerInvariant() -split '[^a-z0-9]+' } | Where-Object { $_.Length -ge 3 -and $_ -notin $skip } | Select-Object -Unique)
}

function Test-YumNameHasPersonal {
    # 5.28.9 (CEO, #78): $true when a game name holds the user name or PC name (Get-YumPersonalWords), a Windows-made PC
    # name ("DESKTOP-4F2K9QX") or a "Users" folder. Same rule as Server\community-worker.js (which knows no names).
    param([string]$Name,[string[]]$Words=$null)
    if($null -eq $Words){ $Words=@(Get-YumPersonalWords) }
    $n=([string]$Name).ToLowerInvariant(); $flat=$n -replace '[^a-z0-9]',''
    if($n -match '(desktop|laptop)-[a-z0-9]{5,}' -or $n -match '(^|[^a-z])users([^a-z]|$)'){ return $true }
    foreach($w in @($Words)){ if($w -and ($n.Contains([string]$w) -or $flat.Contains([string]$w))){ return $true } }
    return $false
}

function Get-YumParentProcessId {
    # The process that started this one (0 = not known). Read-only.
    param([int]$ProcessId)
    try{ return [int](Get-CimInstance Win32_Process -Filter ("ProcessId={0}" -f $ProcessId) -ErrorAction Stop).ParentProcessId }catch{ return 0 }
}

function Test-YumGameRelated {
    # 5.28.9 (CEO, I5): is the newly detected game the same game as the running session - its parent or child process
    # (a starter and the game it starts), or the same game by name (Get-YumGameKey)? -ParentOf: stand-in for tests.
    param([int]$CurrentPid,[string]$CurrentName,[int]$NewPid,[string]$NewName,[scriptblock]$ParentOf=$null)
    if($CurrentPid -le 0 -or $NewPid -le 0){ return $false }
    if((Get-YumGameKey $CurrentName) -and (Get-YumGameKey $CurrentName) -eq (Get-YumGameKey $NewName)){ return $true }
    if($null -eq $ParentOf){ $ParentOf={ param($p) Get-YumParentProcessId -ProcessId $p } }
    try{ if([int](& $ParentOf $NewPid) -eq $CurrentPid){ return $true } }catch{}
    try{ if([int](& $ParentOf $CurrentPid) -eq $NewPid){ return $true } }catch{}
    return $false
}

# 5.28.9 (CEO, I5 - seen in the owner's log: REPO -> "Minecraft" -> REPO within 20 s gave two sessions and two RAM
# cleans; short "Minecraft" blips of 4-14 s each got a clean):
#  (a) the same game (parent/child process or same name, Test-YumGameRelated) keeps the session - no new session,
#      no priority again, no clean; the session follows the real game's program (the child).
#  (b) automatic game-start cleans (after start, or "runs low" from shared results): at most one per 10 minutes.
#  (c) while a session runs, another game takes over only after it has been the detected game for 30 s; back to the
#      session's own process = the session simply goes on. (Its process gone = the new game takes over at once.)
#      5.29.3: and only when it has been in front more than the session's game lately (Test-YumGameTakesOver).
#  (d) the start clean waits until the game has run 30 s - a "game" that lives less gets none.
#  (e) 5.28.9 (CEO, #78): a game becomes a session only once it has run 30 s - then "Game detected" is logged and its
#      priority raised, on the program the session follows by then (the game, not its starter), once. Under 30 s: one
#      short log line, nothing saved, no priority, no clean.
#      5.29.3: and only once it has been in front for about half a minute. A companion game that is just open gets no
#      session, no priority and no clean, and nothing of it is shared. Time nobody plays doesn't count (Update-YumGameOpenTime).
#  (f) it ends ("Game closed") only after it has been missing for 10 s - one missed detection keeps the session.
$script:YumGameConfirmSeconds=30
$script:YumGameCloseGraceSeconds=10
$script:YumGameTakeOverSeconds=30
$script:YumGameCleanAfterSeconds=30
$script:YumGameCleanCooldownMinutes=10

function Invoke-YumGameStartClean {
    # (b)/(d): the one automatic clean for a game session, 30 s in, at most one per 10 minutes. -Now: tests.
    param([datetime]$Now=(Get-Date))
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    $s.CleanChecked=$true
    $last=$null; try{ $last=$script:Yum['GameAutoCleanAt'] }catch{}
    if($null -ne $last -and ($Now-[datetime]$last).TotalMinutes -lt $script:YumGameCleanCooldownMinutes){ Write-YumLog ('Game {0}: no light RAM clean - the last automatic one was {1:N0} min ago (at most one per {2} min).' -f $s.Name,($Now-[datetime]$last).TotalMinutes,$script:YumGameCleanCooldownMinutes); return }
    $prepAge=9999.0; try{ if($null -ne $script:Yum['LastGamePrepUtc']){ $prepAge=($Now.ToUniversalTime()-[datetime]$script:Yum['LastGamePrepUtc']).TotalSeconds } }catch{}
    # 5.28.4 (#12): this runs AFTER the game started (post-start detection), so it is the normal light clean, never a
    # preparation - and none at all when Play with YUMRAM prepared memory for this launch already.
    if([bool]$script:Yum.Config.AutoCleanOnGameStart){
        if($prepAge -lt 330){ Write-YumLog 'Game noticed after Play with YUMRAM prepared memory: no second clean.'; return }
        Write-YumLog 'Game running for 30 s (noticed after it started): a light RAM clean, not a pre-launch preparation.'
        $script:Yum['GameAutoCleanAt']=$Now; [void](Request-YumCleanup -Force); return
    }
    # 5.28.7: other players' shared results say this game runs low on memory on PCs like this one - free memory now.
    if($null -ne $s.Community -and [bool]$s.Community.RunsLow -and $prepAge -ge 330){
        $cm=$s.Community; Write-YumLog ('Shared results: {0} often runs low on memory on {1} GB PCs ({2} PCs) - a light RAM clean now.' -f $cm.Game,$cm.RamBand,$cm.Pcs)
        $script:Yum['GameAutoCleanAt']=$Now; [void](Request-YumCleanup -Force)
    }
}

function Close-YumGameSessionState {
    # Ends the running game session: a confirmed one is saved (Stop-YumGameSession) and, with -Closed, "Game closed." is
    # logged; one that ran under 30 s is dropped with one short log line - it was not a game session (e).
    param([switch]$Closed)
    $s=$script:Yum.GameSession; if($null -eq $s){ return }
    if($s.ContainsKey('Confirmed') -and -not [bool]$s['Confirmed']){
        $long=$false; try{ $long=($null -ne $s['LastSeen'] -and ([datetime]$s['LastSeen']-[datetime]$s.Started).TotalSeconds -ge $script:YumGameConfirmSeconds) }catch{}
        if($long){ Write-YumLog ('{0} PID {1} was open but not played - no game session.' -f $s.Name,$s.ProcessId) }
        else{ Write-YumLog ('{0} PID {1} ran under {2} s - not counted as a game.' -f $s.Name,$s.ProcessId,$script:YumGameConfirmSeconds) }
        $script:Yum.GameSession=$null; return
    }
    if($Closed){ Write-YumLog 'Game closed.' }
    Stop-YumGameSession
}

function Update-YumGameState {
    # -Now / -ParentOf / -IsAlive: stand-ins for tests (the clock, a process's parent, whether a process still runs).
    # -CareOff (Q-019): Automatic care is off - the game is followed the same way, but no memory is freed for it.
    param([Parameter(Mandatory)]$Snapshot,[datetime]$Now=(Get-Date),[scriptblock]$ParentOf=$null,[scriptblock]$IsAlive=$null,[switch]$CareOff)
    try {
        if($null -eq $IsAlive){ $IsAlive={ param($p) try{ [void][Diagnostics.Process]::GetProcessById([int]$p); $true }catch{ $false } } }
        $idle=$false; try{ if($null -ne $Snapshot.Game.PSObject.Properties['Idle']){ $idle=[bool]$Snapshot.Game.Idle } }catch{}
        Set-YumGameIdle -Idle $idle
        if(-not (Test-YumGameDetectionOn)){
            # Q-019 (CEO): "Detect games automatically" is off. Only "a game runs, stay quiet" is known. A session that was
            # running when the switch was turned off is dropped, not saved. No game is named in the log.
            $script:Yum['QuietGameRunning']=((Get-YumGamePidToProtect -Snapshot $Snapshot) -gt 0)
            if($null -ne $script:Yum.GameSession){ $script:Yum.GameSession=$null; Remove-YumRunningGame; Write-YumLog 'Detecting games was turned off: the running game session ends and is not kept.' }
            [void](Restore-YumGamePriority)
            $script:Yum.GameWasRunning=$false; $script:Yum.LastGamePid=0; $script:Yum['GameCandidate']=$null
            return
        }
        $script:Yum['QuietGameRunning']=$false
        $isGame=[bool]$Snapshot.Game.Detected
        if($isGame -and $null -ne $Snapshot.Game.PSObject.Properties['Key'] -and (Test-YumNotGame -Key ([string]$Snapshot.Game.Key))){ $isGame=$false }   # said so just now; the next look leaves it out
        if($isGame){
            $gPid=[int]$Snapshot.Game.ProcessId; $gName=[string]$Snapshot.Game.ProcessName
            $title=''; try{ if($Snapshot.Game.PSObject.Properties['Title']){ $title=[string]$Snapshot.Game.Title } }catch{}
            # 5.28.9 (CEO, #78 privacy MUST): kept on this PC only (Local) unless a game store's library named it (Title) or
            # YUMRAM knows the game (Test-YumKnownGameName). A program found only through a "Games" folder or an Unreal
            # "-Shipping" name keeps working here (priority, cleans, the Game page) but is never shared.
            $local=-not ((-not [string]::IsNullOrWhiteSpace($title)) -or (Test-YumKnownGameName $gName))
            $shown=Get-YumGameShownName -ProcessName $gName -Title $title
            $s=$script:Yum.GameSession
            $start=$false; $since=$Now
            if($null -eq $s){ $start=$true }
            elseif([int]$s.ProcessId -eq $gPid){ $script:Yum['GameCandidate']=$null }
            elseif(Test-YumGameRelated -CurrentPid ([int]$s.ProcessId) -CurrentName ([string]$s.Name) -NewPid $gPid -NewName $shown -ParentOf $ParentOf){
                # (a) the same game: the session goes on and follows the game's own program (the child, or the newer one).
                $script:Yum['GameCandidate']=$null
                $child=$true; try{ if($null -ne $ParentOf){ $child=([int](& $ParentOf ([int]$s.ProcessId)) -ne $gPid) }else{ $child=((Get-YumParentProcessId -ProcessId ([int]$s.ProcessId)) -ne $gPid) } }catch{}
                if($child){
                    Write-YumLog ('Game goes on: {0} PID {1} is the same game as {2} PID {3} - same session, no new RAM clean.' -f $gName,$gPid,$s.Name,$s.ProcessId)
                    $s.ProcessId=$gPid; if($title -or $gName -match '(?i)-(Win64|WinGDK)-Shipping$'){ $s.Name=$shown }
                    $s['Local']=([bool]$s['Local'] -or $local)
                    $script:Yum.LastGamePid=$gPid
                    # (e) the game's own program started after the session was confirmed: it gets the priority (once).
                    if([bool]$s['Confirmed'] -and [int]$s['PriorityPid'] -ne $gPid){ $s['PriorityPid']=$gPid; try{$gp=Get-Process -Id $gPid -ErrorAction Stop;[void](Set-YumGamePriority -Process $gp)}catch{} }
                }
            }
            elseif(-not [bool](& $IsAlive ([int]$s.ProcessId))){ $start=$true }   # the session's game is gone: the new one at once
            else{
                # (c) another game: it takes over only after being the detected game for 30 s.
                $c=$script:Yum['GameCandidate']
                if($null -eq $c -or [int]$c.Pid -ne $gPid){ $script:Yum['GameCandidate']=@{Pid=$gPid;Name=$gName;Since=$Now}; Write-YumLog ('Another game noticed: {0} PID {1} - {2} stays the game unless this one is still the game in {3} s.' -f $gName,$gPid,$s.Name,$script:YumGameTakeOverSeconds) }
                elseif(($Now-[datetime]$c.Since).TotalSeconds -ge $script:YumGameTakeOverSeconds -and (Test-YumGameTakesOver -Snapshot $Snapshot -OldPid ([int]$s.ProcessId))){ $start=$true; $since=[datetime]$c.Since; if($null -eq $s['LastSeen'] -or [datetime]$s['LastSeen'] -gt $since){ $s['LastSeen']=$since } }   # played since then; the first one ended then
            }
            if($start){
                $script:Yum['GameCandidate']=$null
                [void](Restore-YumGamePriority)   # another game takes over: the one before gets its own priority back
                $script:Yum.GameWasRunning=$true
                $script:Yum.LastGamePid=$gPid
                if($null -ne $script:Yum.GameSession){ Close-YumGameSessionState }
                Start-YumGameSession -Snapshot $Snapshot -Name $shown -Now $since
                $n=$script:Yum.GameSession; $n['Confirmed']=$false; $n['Local']=$local; $n['PriorityPid']=0; $n['MissingSince']=$null; $n['CareOff']=[bool]$CareOff
            }
            $s=$script:Yum.GameSession
            if($null -ne $s){
                $s['LastSeen']=$Now; $s['MissingSince']=$null
                Update-YumGameOpenTime -Session $s -Snapshot $Snapshot -Now $Now
                if(-not $CareOff){ $s['CareOff']=$false }   # Automatic care was on for at least a part of this game
                # (e) 30 s in: now it is a game session - logged once, priority on the program it follows by now.
                if(-not [bool]$s['Confirmed'] -and ($Now-[datetime]$s.Started).TotalSeconds -ge $script:YumGameConfirmSeconds -and (Test-YumGameReallyPlayed -Snapshot $Snapshot)){
                    $s['Confirmed']=$true
                    Write-YumLog ("Game detected: {0} PID {1}" -f $gName,$gPid)
                    $s['PriorityPid']=[int]$s.ProcessId
                    try{$gp=Get-Process -Id ([int]$s.ProcessId) -ErrorAction Stop;[void](Set-YumGamePriority -Process $gp)}catch{}
                }
                # (d) the start clean, once the game has run 30 s (and (b) at most one per 10 minutes).
                if([bool]$s['Confirmed'] -and -not [bool]$s['CleanChecked'] -and ($Now-[datetime]$s.Started).TotalSeconds -ge $script:YumGameCleanAfterSeconds){ if($CareOff){ $s['CleanChecked']=$true }else{ Invoke-YumGameStartClean -Now $Now } }
            }
            Update-YumGameSession -Snapshot $Snapshot -CareOff:$CareOff
            [void](Save-YumRunningGame -Now $Now)   # Q-014
        } else {
            $s=$script:Yum.GameSession
            if($null -ne $s){
                # (f) a short gap (a missed detection, a game restarting its window) keeps the session.
                if($null -eq $s['MissingSince']){ $s['MissingSince']=$Now }
                if(($Now-[datetime]$s['MissingSince']).TotalSeconds -lt $script:YumGameCloseGraceSeconds){ return }
                Close-YumGameSessionState -Closed
            }elseif($script:Yum.GameWasRunning){ Write-YumLog 'Game closed.' }
            $script:Yum.GameWasRunning=$false;$script:Yum.LastGamePid=0;$script:Yum['GameCandidate']=$null
        }
    } catch {Write-YumLogException -Context 'Game state update failed' -Exception $_.Exception}
}

function Invoke-YumGameFollowTick {
    # Q-019: called about once a second by the controller. Follows the game while Automatic care is on, or while the small
    # game watch runs instead (Core\Telemetry.ps1). -Now: tests.
    #  - Automatic care turned on or off during a game: the other one takes over, and the same session goes on. Until the
    #    new one has looked for the first time, nothing is decided (an older look would say "no game" or a closed one).
    #  - nobody looks any more (the watch can't start): the running session ends and is saved, and the last reading is
    #    cleared. Before, it stayed open and "a game is running" stayed true until YUMRAM closed.
    param([datetime]$Now=(Get-Date))
    $y=$script:Yum; $care=[bool]$y.MonitoringActive
    if($care -or $null -ne $y['GameWatchPowerShell']){
        $y['GameLookOffSince']=$null
        $since=$y['GameLookSince']; $look=$null; try{ $look=$y.TelemetryCache['LastGame'] }catch{}
        if($null -ne $since -and ($null -eq $look -or [datetime]$look -lt [datetime]$since) -and ($Now-[datetime]$since).TotalSeconds -lt 30){ return }
        $snap=Get-YumSnapshotCopy
        if($null -ne $snap){ Update-YumGameState -Snapshot $snap -Now $Now -CareOff:(-not $care) }
        return
    }
    $snap=Get-YumSnapshotCopy; $seen=((Get-YumGamePidToProtect -Snapshot $snap) -gt 0 -or [bool]$y['QuietGameRunning'])
    if($null -eq $y.GameSession -and -not [bool]$y.GameWasRunning -and -not $seen){ $y['GameLookOffSince']=$null; return }
    if($null -eq $y['GameLookOffSince']){ $y['GameLookOffSince']=$Now }
    # one of the two is about to take over (the window's timer does it within a second)
    if(($null -ne $y.TelemetryTimer -or (Test-YumGameWatchWanted)) -and ($Now-[datetime]$y['GameLookOffSince']).TotalSeconds -lt 30){ return }
    $y['GameLookOffSince']=$null
    Clear-YumGameReading
    if($null -ne $y.GameSession){ Write-YumLog 'YUMRAM no longer looks for games: the running game session ends here.'; Close-YumGameSessionState }
    $y.GameWasRunning=$false; $y.LastGamePid=0; $y['GameCandidate']=$null; $y['QuietGameRunning']=$false; $y['GameIdle']=$false
}