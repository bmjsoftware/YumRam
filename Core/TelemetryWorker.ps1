#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
param(
    [Parameter(Mandatory=$true)]$Cache,
    [Parameter(Mandatory=$true)]$Config,
    [Parameter(Mandatory=$true)]$StopEvent,
    [Parameter(Mandatory=$true)][ValidateSet('Core','Aux','Watch')][string]$Mode
)

function Publish-Core {
    param($Memory,$CPU)
    [System.Threading.Monitor]::Enter($Cache.SyncRoot)
    try {
        $old = $Cache['Snapshot']
        $game = if ($null -ne $old) { $old.Game } else { [pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false} }
        $gpu = if ($null -ne $old) { [double]$old.GPU3D } else { 0.0 }
        $fg = if ($null -ne $old) { [int]$old.ForegroundProcessId } else { 0 }
        $now=Get-Date
        $Cache['Snapshot']=[pscustomobject]@{Timestamp=$now;Memory=$Memory;CPU=[double]$CPU;GPU3D=$gpu;ForegroundProcessId=$fg;Game=$game}
        $Cache['LastCore']=$now
        $Cache['CoreCount']=[int]$Cache['CoreCount']+1; $Cache['SnapshotVersion']=[int]$Cache['SnapshotVersion']+1
    } finally { [System.Threading.Monitor]::Exit($Cache.SyncRoot) }
}

function Publish-Aux {
    param($Gpu,$Game,$ForegroundPid,[bool]$GpuSampled,[bool]$GameSampled)
    [System.Threading.Monitor]::Enter($Cache.SyncRoot)
    try {
        $old=$Cache['Snapshot']
        if($null -eq $old){ return }
        # 5.3.1: publish only when something was sampled, and never bump SnapshotVersion here.
        # The aux loop used to republish every 200 ms, so the UI redrew the graph ~4x/s and the
        # 60-point graph filled with duplicate memory points (only ~15 s of history).
        # The next core sample (every TelemetryIntervalSeconds) carries GPU/game into the UI.
        if(-not $GpuSampled -and -not $GameSampled){ return }
        $now=Get-Date
        $Cache['Snapshot']=[pscustomobject]@{Timestamp=$old.Timestamp;Memory=$old.Memory;CPU=$old.CPU;GPU3D=[double]$Gpu;ForegroundProcessId=[int]$ForegroundPid;Game=$Game}
        if($GpuSampled){$Cache['LastGpu']=$now}
        if($GameSampled){$Cache['LastGame']=$now}
        $Cache['AuxCount']=[int]$Cache['AuxCount']+1
    } finally { [System.Threading.Monitor]::Exit($Cache.SyncRoot) }
}

function Publish-Watch {
    # Q-019: what the game watch saw (mode Watch). $Memory $null (it could not be read): the last memory reading stays.
    # SnapshotVersion and LastCore stay as they are: those belong to Automatic care's own readings.
    param($Memory,[double]$CPU,$Game,$ForegroundPid,[bool]$Looked,[datetime]$At)
    [System.Threading.Monitor]::Enter($Cache.SyncRoot)
    try {
        $old=$Cache['Snapshot']
        $mem=if($null -ne $Memory){$Memory}elseif($null -ne $old){$old.Memory}else{$null}
        $gpu=if($null -ne $old){[double]$old.GPU3D}else{0.0}
        $when=if($null -ne $Memory -or $null -eq $old){Get-Date}else{$old.Timestamp}   # an old memory reading keeps its old time
        if($null -ne $mem){ $Cache['Snapshot']=[pscustomobject]@{Timestamp=$when;Memory=$mem;CPU=$CPU;GPU3D=$gpu;ForegroundProcessId=[int]$ForegroundPid;Game=$Game} }
        if($Looked){$Cache['LastGame']=$At}
    } finally { [System.Threading.Monitor]::Exit($Cache.SyncRoot) }
}

function Fail-Worker {
    param([Exception]$Exception)
    try {
        [System.Threading.Monitor]::Enter($Cache.SyncRoot)
        $Cache['ErrorCount']=[int]$Cache['ErrorCount']+1
        $Cache['LastError']=$Exception.Message
    } finally { [System.Threading.Monitor]::Exit($Cache.SyncRoot) }
}

function Get-MemoryFast {
    try {
        if("YumRamNative" -as [type]){
            $status=New-Object YumRamNative+MEMORYSTATUSEX
            if([YumRamNative]::GlobalMemoryStatusEx($status)){
                $total=[double]$status.ullTotalPhys/1GB
                $available=[double]$status.ullAvailPhys/1GB
                $used=[math]::Max(0.0,$total-$available)
                return [pscustomobject]@{TotalBytes=[uint64]$status.ullTotalPhys;AvailableBytes=[uint64]$status.ullAvailPhys;UsedBytes=[uint64]($status.ullTotalPhys-$status.ullAvailPhys);TotalGB=$total;UsedGB=$used;AvailableGB=$available;UsedPercent=$(if($total -gt 0){$used/$total*100}else{0})}
            }
        }
    } catch {}
    try {
        $os=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $total=[double]$os.TotalVisibleMemorySize/1MB
        $available=[double]$os.FreePhysicalMemory/1MB
        $used=[math]::Max(0.0,$total-$available)
        return [pscustomobject]@{TotalBytes=[uint64]($os.TotalVisibleMemorySize*1KB);AvailableBytes=[uint64]($os.FreePhysicalMemory*1KB);UsedBytes=[uint64](($os.TotalVisibleMemorySize-$os.FreePhysicalMemory)*1KB);TotalGB=$total;UsedGB=$used;AvailableGB=$available;UsedPercent=$(if($total -gt 0){$used/$total*100}else{0})}
    } catch { return $null }
}

function Get-ForegroundPid {
    try {
        if("YumRamForegroundNative" -as [type]){
            $hwnd=[YumRamForegroundNative]::GetForegroundWindow()
            if($hwnd -ne [IntPtr]::Zero){$foregroundPid=0;[void][YumRamForegroundNative]::GetWindowThreadProcessId($hwnd,[ref]$foregroundPid);return [int]$foregroundPid}
        }
    } catch {}
    return 0
}

$script:KnownGameSet=$null
# 5.28.7: games in a game library folder count too (Steam, Epic, GOG, Xbox, EA, Ubisoft, Riot, any "Games" folder).
# 5.28.8 (CEO): also Battle.net games (installed straight into "Call of Duty", "Overwatch"... with no library word) and
# HoYoPlay / older miHoYo installs ("Genshin Impact game"), Rockstar Games and the Amazon Games library; more launchers,
# game clients and anti-cheat never count (Rockstar's Launcher and Social Club folders and its Play* starters included).
# Before, only the 32 names in KnownGames were noticed here, so most Steam games never started a game session -
# the "Detect games automatically" switch only reached a helper the live loop did not use. Each new process's
# path is looked up once (QueryFullProcessImageName, limited rights - works for games running as administrator).
$script:GameFolderCache=New-Object 'System.Collections.Generic.Dictionary[int,string]'
$script:YumEpicFolders=$null; $script:YumEpicStamp=''; $script:YumEpicNext=[datetime]::MinValue
function Get-YumEpicGameFolders {
    # 5.29.3 (Q-014): where Epic's launcher says it installed its games, whatever the folder is called ("D:\Spiele\Hades").
    # Read from the launcher's own install records (one small JSON file per install), at most once a minute and only again
    # when they changed. Games only: no add-ons, engines or plug-ins. Returns @{Folder;Title}, longest folder first; the title
    # is the store's own name for the game. -Path: tests.
    param([string]$Path='',[switch]$Fresh)
    if(-not $Path){ $Path=Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests' }
    if(-not $Fresh -and $null -ne $script:YumEpicFolders -and [datetime]::UtcNow -lt $script:YumEpicNext){ return $script:YumEpicFolders }
    $script:YumEpicNext=[datetime]::UtcNow.AddMinutes(1)
    try{
        $files=@(); if([IO.Directory]::Exists($Path)){ $files=@([IO.DirectoryInfo]::new($Path).GetFiles('*.item') | Select-Object -First 500) }
        $stamp=($Path+'|'+(@($files | ForEach-Object { '{0}:{1}:{2}' -f $_.Name,$_.Length,$_.LastWriteTimeUtc.Ticks }) -join '|'))
        if($null -ne $script:YumEpicFolders -and $stamp -eq $script:YumEpicStamp){ return $script:YumEpicFolders }
        $list=New-Object System.Collections.Generic.List[object]
        foreach($f in $files){
            try{
                if($f.Length -lt 2 -or $f.Length -gt 5MB){ continue }
                $j=[IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json
                $dir=''; $name=''; $cat=@()
                if($j.PSObject.Properties['InstallLocation']){ $dir=([string]$j.InstallLocation).Replace('/','\').TrimEnd('\') }
                if($j.PSObject.Properties['DisplayName']){ $name=([string]$j.DisplayName).Trim() }
                if($j.PSObject.Properties['AppCategories']){ $cat=@($j.AppCategories | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
                if($dir -notmatch '^[A-Za-z]:\\[^\\]' -or $cat -notcontains 'games' -or @($cat | Where-Object { $_ -match '^(addons|plugins|engines)(/|$)' -and $_ -ne 'addons/launchable' }).Count){ continue }
                $list.Add([pscustomobject]@{Folder=($dir+'\');Title=$name})
            }catch{}   # a record that is being written, or is not one
        }
        $script:YumEpicFolders=@($list.ToArray() | Sort-Object { $_.Folder.Length } -Descending); $script:YumEpicStamp=$stamp
    }catch{ if($null -eq $script:YumEpicFolders){ $script:YumEpicFolders=@() } }
    return $script:YumEpicFolders
}
function Get-YumEpicGame {
    # The Epic game a program belongs to (@{Folder;Title}), or $null. Pure when -Folders is given.
    param([string]$Path,$Folders=$null)
    if([string]::IsNullOrWhiteSpace($Path)){ return $null }
    if($null -eq $Folders){ $Folders=Get-YumEpicGameFolders }
    foreach($e in @($Folders)){ if($null -ne $e -and $Path.StartsWith([string]$e.Folder,[StringComparison]::OrdinalIgnoreCase)){ return $e } }
    return $null
}
function Get-GameVerdict {
    # Is this program a game, and what does its store call it? @{IsGame;Title}. The library folder's name comes first, as
    # before; Epic's own title is used where the folder says nothing (never the folder's name: it can be the user's own).
    # A title with the Windows or PC name in it is never sent (Test-YumNameHasPersonal, Core\Games.ps1).
    param([string]$Name,[string]$Path,$EpicFolders=$null)
    $e=Get-YumEpicGame -Path $Path -Folders $EpicFolders
    $is=((Test-GameFolderPath -Name $Name -Path $Path -InStore:($null -ne $e)) -or (Test-UnrealGameName -Name $Name -Path $Path))
    if(-not $is){ return [pscustomobject]@{IsGame=$false;Title=''} }
    $t=Get-GameTitleFromPath -Path $Path
    if(-not $t -and $null -ne $e){ $t=([string]$e.Title -replace '[\u2122\u00AE\u00A9|]','').Trim() }
    return [pscustomobject]@{IsGame=$true;Title=$t}
}
function Test-GameFolderPath {
    # $true when an executable at $Path, called $Name, is a game (not a launcher, crash reporter, installer or helper).
    # -InStore (Q-014): a store says it is one of its games, so the folder needs no library word.
    param([string]$Name,[string]$Path,[switch]$InStore)
    if([string]::IsNullOrWhiteSpace($Path)){ return $false }
    $lp=$Path.ToLowerInvariant()
    $bnet='\\(call of duty|overwatch|diablo iv|diablo iii|diablo ii resurrected|world of warcraft|hearthstone|starcraft ii|starcraft|heroes of the storm|warcraft iii|warcraft rumble)\\'
    # QA 6704474: only HoYoPlay's games folder - the launcher folder beside it holds its helpers (QtWebEngineProcess, 7z).
    $hoyo='\\hoyoplay\\games\\|\\(genshin impact|honkai star rail|star rail|zenless zone zero|honkai impact 3rd)( game(s)?)?\\'
    $libs='\\steamapps\\common\\|\\epic games\\|\\gog games\\|\\gog galaxy\\games\\|\\xboxgames\\|\\ea games\\|\\ubisoft game launcher\\games\\|\\riot games\\|\\rockstar games\\|\\amazon games\\library\\|\\games\\'
    if(-not $InStore -and $lp -notmatch ($libs+'|'+$bnet+'|'+$hoyo)){ return $false }
    # A game's name in Documents (Documents\Call of Duty\players) is its settings folder, not an install.
    if(-not $InStore -and $lp -match '\\users\\[^\\]+\\(onedrive[^\\]*\\)?documents\\' -and $lp -notmatch $libs){ return $false }
    # 5.28.8: Ubisoft's own game library sits inside "Ubisoft Game Launcher" - its games are not the launcher.
    $lpx=$lp.Replace('\ubisoft game launcher\games\','\ubisoft-games\')
    if($lpx -match '\\engine\\binaries\\|\\steamworks shared\\|\\_commonredist\\|\\redist\\|\\redistributables?\\|\\directx\\|\\prereq|\\installers?\\|\\support\\|\\riot client\\|\\social club\\|\\steamvr\\|\\[^\\]*launcher[^\\]*\\|\\[^\\]*(editor|tools?|sdk|mod ?tools?|dedicated server)\\'){ return $false }   # 5.28.7 (#53): any launcher / editor / tools folder
    if($Name -match '(?i)shadercompileworker|unreallightmass|unrealpak|launcher|crash|report|anticheat|easyanticheat|^eac|beservice|battleye|setup|install|redist|unins|helper|updater|webhelper|cef|prereq|dxsetup|bootstrap|vc_?redist|dotnet|overlay|^steam$|steamerror|unitycrashhandler|epicgameslauncher|riotclient|^battle\.net|ubisoftconnect|eadesktop|galaxyclient|xboxpcapp|gamebar|editor|tool|modupload|uploader|extractor|sdk|server|dedicated|config|settings|modmanager|mod_manager|benchmark|^leagueclient|^vgc$|^vgtray$|gameguard|gamemon|xigncode|^ace-|anticheatexpert|faceit|^bedaisy|blizzarderror|voiceproxy|^agent$|^hyp$|gamelaunchhelper|^play(gtav|rdr2)$'){ return $false }
    return $true
}
function Test-UnrealGameName {
    # 5.28.9 (CEO, I6): an Unreal Engine game's own program is "<project>-Win64-Shipping.exe" (or -WinGDK- for Xbox / Game
    # Pass) - a game wherever it is installed, also in a folder with no library word ("D:\My games 2\..."). Not in
    # Windows' own folders.
    param([string]$Name,[string]$Path)
    if($Name -notmatch '(?i)-(Win64|WinGDK)-Shipping$'){ return $false }
    if([string]::IsNullOrWhiteSpace($Path)){ return $false }
    return ($Path -notmatch '(?i)^[a-z]:\\windows\\')
}
function Get-GameTitleFromPath {
    # 5.28.9 (CEO, I6): the game's name people know - its install folder in the library ("...\steamapps\common\Lightyear
    # Frontier\FarMech\Binaries\Win64\FarMech-Win64-Shipping.exe" -> "Lightyear Frontier"), so the starter
    # (LightyearFrontier.exe) and the real game (FarMech-Win64-Shipping.exe) are one game. '' when there is no library folder.
    # 5.28.9 (CEO, #78): ONLY the folder right under a game store's own library (Steam, Epic, GOG, Xbox, EA, Ubisoft, Riot,
    # Rockstar, Amazon, HoYoPlay) - never a folder called "Games" of the user's own ("D:\Games\Jane Smith\..."), never
    # anything under C:\Users\<name>, and never a folder name with the Windows user name or PC name in it.
    param([string]$Path)
    if([string]::IsNullOrWhiteSpace($Path)){ return '' }
    if($Path -match '(?i)^[a-z]:\\users\\'){ return '' }
    $m=[regex]::Match($Path,'(?i)\\(?:steamapps\\common|epic games|gog games|gog galaxy\\games|xboxgames|ea games|ubisoft game launcher\\games|riot games|rockstar games|amazon games\\library|hoyoplay\\games)\\(?<t>[^\\]+)\\')
    if(-not $m.Success){ return '' }
    $t=$m.Groups['t'].Value.Trim()
    if($t -match '(?i)^(content|binaries|win64|bin|game|games)$'){ return '' }
    $skip=@('desktop','laptop','user','users','admin','administrator','owner','home','win','windows','computer','default','public','guest')
    $lt=($t.ToLowerInvariant() -replace '[^a-z0-9]','')
    foreach($w in @(@($env:USERNAME,$env:COMPUTERNAME) | ForEach-Object { ([string]$_).ToLowerInvariant() -split '[^a-z0-9]+' })){ if($w.Length -ge 3 -and $w -notin $skip -and $lt.Contains($w)){ return '' } }
    return $t
}
# 5.29.3 (owner: "what if people play more than one game", for example with a small companion game on the desktop): how long
# each running game has been the one in front. Kept in memory only, by process number.
$script:GameFront=@{}; $script:GameFrontAt=$null
$script:GameIdleMinutes=15   # not in front for this long, and nothing full screen: open, but nobody is playing it
function Test-SameGameFolder {
    # $true when the program in front belongs to the game: one of them lies in the other's folder (some games open their window
    # from a second program). Not a launcher whose folder holds the whole library ("Steam\steamapps\common\...").
    param([string]$GamePath,[string]$FrontPath)
    if([string]::IsNullOrWhiteSpace($GamePath) -or [string]::IsNullOrWhiteSpace($FrontPath)){ return $false }
    try{ $g=[IO.Path]::GetDirectoryName($GamePath).TrimEnd('\')+'\'; $f=[IO.Path]::GetDirectoryName($FrontPath).TrimEnd('\')+'\' }catch{ return $false }
    if($g.Length -le 3 -or $f.Length -le 3){ return $false }
    if($f.StartsWith($g,[StringComparison]::OrdinalIgnoreCase)){ return $true }
    return ($g.StartsWith($f,[StringComparison]::OrdinalIgnoreCase) -and $g.Substring($f.Length) -notmatch '(?i)(^|\\)(steamapps|games|library)\\')
}
function Get-GameKey {
    # What "This isn't a game" remembers: the program's place on this PC, or its name when Windows doesn't tell the place. The
    # version number in a Microsoft Store folder is left out, because it changes with every update.
    param([string]$Path,[string]$Name)
    if([string]::IsNullOrWhiteSpace($Path)){ return $Name.ToLowerInvariant() }
    return ([regex]::Replace($Path.ToLowerInvariant(),'(\\windowsapps\\[^\\_]+)_[^\\]*','$1'))
}
function Select-CountedGames {
    # The running games without those the user said aren't games ("name|key" in NotGames). Notes each one's key.
    param([object[]]$Hits,$NotGames)
    $no=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach($n in @($NotGames)){ $s=[string]$n; $i=$s.IndexOf('|'); if($i -ge 0){ [void]$no.Add($s.Substring($i+1)) } }
    foreach($h in @($Hits | Where-Object { $null -ne $_ })){
        $path=''; if($null -ne $h.PSObject.Properties['Path']){ $path=[string]$h.Path }
        $key=Get-GameKey -Path $path -Name ([string]$h.ProcessName)
        if($no.Contains($key)){ continue }
        Add-Member -InputObject $h -NotePropertyName Key -NotePropertyValue $key -Force; $h
    }
}
function Update-GameFront {
    # Notes for every running game how long it has been in front (Score, in seconds; older time counts half after every 10
    # minutes) and when it last was (Last). Returns $true when no running game is being played (Idle). A game counts as played
    # when it starts, while it or a program from its folder is in front, and while anything is full screen. Tests give -Now.
    # Every hit also gets FrontScore and FrontAt (when it was last really in front, $null = never): Core\Games.ps1 starts a
    # session, a start clean and sharing only for a game somebody plays.
    param([object[]]$Hits,[int]$ForegroundPid=0,[string]$ForegroundPath='',[bool]$FullScreen=$false,[datetime]$Now=(Get-Date))
    $dt=0.0; if($null -ne $script:GameFrontAt){ $dt=[math]::Max(0.0,[math]::Min(60.0,($Now-[datetime]$script:GameFrontAt).TotalSeconds)) }; $script:GameFrontAt=$Now
    $next=@{}; $idle=$true
    foreach($h in @($Hits | Where-Object { $null -ne $_ })){
        $id=[int]$h.ProcessId; $r=$script:GameFront[$id]
        if($null -eq $r -or [string]$r.Name -ne [string]$h.ProcessName){ $r=@{Name=[string]$h.ProcessName;Score=0.0;Last=$Now;Front=$null} }
        $r.Score=[double]$r.Score*[math]::Pow(0.5,$dt/600.0)
        $path=''; if($null -ne $h.PSObject.Properties['Path']){ $path=[string]$h.Path }
        if($ForegroundPid -gt 0 -and ($id -eq $ForegroundPid -or (Test-SameGameFolder -GamePath $path -FrontPath $ForegroundPath) -or ($FullScreen -and [string]::IsNullOrWhiteSpace($ForegroundPath)))){ $r.Score+=$dt; $r.Last=$Now; $r.Front=$Now }
        elseif($FullScreen){ $r.Last=$Now }
        if(($Now-[datetime]$r.Last).TotalMinutes -lt $script:GameIdleMinutes){ $idle=$false }
        $next[$id]=$r; Add-Member -InputObject $h -NotePropertyName FrontScore -NotePropertyValue ([double]$r.Score) -Force
        Add-Member -InputObject $h -NotePropertyName FrontAt -NotePropertyValue $r.Front -Force
    }
    $script:GameFront=$next
    return $idle
}
function Test-ForegroundFullScreen {
    # The window in front covers its whole screen (a game, a film). The desktop itself doesn't count.
    try{ return [YumRamFullScreen]::IsFullScreen() }catch{ return $false }
}
function Select-GameHit {
    # 5.28.9 (CEO, I5/I6): several game processes at once (an Unreal game's starter and its "-Win64-Shipping" child, a
    # game and its own helper) - before, the first one in Windows' process list won, so detection could flip between
    # them. Now: the one in front (the foreground window's process), else an Unreal "-Shipping" program, else the one
    # using the most memory. Pure (tests use it): hits = @{ProcessId;ProcessName;Title;WorkingSet}.
    param([object[]]$Hits,[int]$ForegroundPid=0)
    $h=@($Hits | Where-Object { $null -ne $_ })
    if(-not $h.Count){ return $null }
    $fg=@($h | Where-Object { [int]$_.ProcessId -eq $ForegroundPid -and $ForegroundPid -gt 0 }) | Select-Object -First 1
    if($null -ne $fg){ return $fg }
    # 5.29.3: nothing in front is a game: the one that was played most lately stays the game, also beside a second one that
    # uses more memory. Otherwise a look at another window cut the game's session in two.
    $played=@($h | Where-Object { $null -ne $_.PSObject.Properties['FrontScore'] -and [double]$_.FrontScore -ge 1 } | Sort-Object { [double]$_.FrontScore } -Descending) | Select-Object -First 1
    if($null -ne $played){ return $played }
    $ship=@($h | Where-Object { [string]$_.ProcessName -match '(?i)-(Win64|WinGDK)-Shipping$' } | Sort-Object { [int64]$_.WorkingSet } -Descending) | Select-Object -First 1
    if($null -ne $ship){ return $ship }
    return (@($h | Sort-Object { [int64]$_.WorkingSet } -Descending) | Select-Object -First 1)
}
function Get-GameImagePath {
    param([int]$ProcessId)
    try{
        if(-not ('YumGameProbe' -as [type])){
            Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class YumGameProbe {
  [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder name, ref int size);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public static string ImagePath(int pid) {
    IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return "";
    try { var sb = new StringBuilder(1024); int n = sb.Capacity; return QueryFullProcessImageName(h, 0, sb, ref n) ? sb.ToString() : ""; }
    finally { CloseHandle(h); }
  }
}
"@
        }
        return [YumGameProbe]::ImagePath($ProcessId)
    }catch{ return '' }
}
function Get-GameSnapshot {
    # 5.3.1: one case-insensitive HashSet lookup per process instead of a nested loop with a
    # regex -replace per (process x game) pair (~6x less CPU).
    if($null -eq $script:KnownGameSet){
        $script:KnownGameSet=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach($g in @($Config.KnownGames)){ if(-not [string]::IsNullOrWhiteSpace([string]$g)){ [void]$script:KnownGameSet.Add(([string]$g -replace '\.exe$','')) } }
    }
    $byFolder=$true; try{ if($Config.Contains('AutoDetectGames')){ $byFolder=[bool]$Config['AutoDetectGames'] } }catch{}
    try {
        $all=[System.Diagnostics.Process]::GetProcesses()
        if($script:GameFolderCache.Count -gt 3000){ $script:GameFolderCache.Clear() }
        # 5.28.9 (CEO, I5/I6): every game process is collected, then one is chosen (Select-GameHit) - not the first found.
        $hits=New-Object System.Collections.Generic.List[object]
        foreach($p in $all){
            try {
                if($p.Id -eq $PID -or $p.Id -le 4){continue}
                if($script:KnownGameSet.Contains($p.ProcessName)){
                    # 5.28.7 (#53): a known name inside a launcher folder is the launcher (Minecraft Launcher\Minecraft.exe)
                    $kp=[string](Get-GameImagePath -ProcessId ([int]$p.Id))
                    if($kp -notmatch '(?i)\\[^\\]*launcher[^\\]*\\'){ $hits.Add([pscustomobject]@{ProcessId=[int]$p.Id;ProcessName=$p.ProcessName;Title=(Get-GameTitleFromPath -Path $kp);WorkingSet=[int64]$p.WorkingSet64;Detected=$true}) }
                    continue
                }
                if(-not $byFolder){ continue }
                # cached per process id; the name is stored with it so a reused id is looked up again. Value: name|0, or
                # name|1|<title> for a game.
                $seen=$null
                if(-not $script:GameFolderCache.TryGetValue([int]$p.Id,[ref]$seen) -or -not $seen.StartsWith($p.ProcessName+'|')){
                    $ip=Get-GameImagePath -ProcessId ([int]$p.Id)
                    $v=Get-GameVerdict -Name $p.ProcessName -Path $ip
                    $seen=$p.ProcessName+'|'+$(if($v.IsGame){'1|'+$v.Title}else{'0'}); $script:GameFolderCache[[int]$p.Id]=$seen
                }
                $parts=$seen.Substring($p.ProcessName.Length+1)
                if($parts.StartsWith('1')){ $hits.Add([pscustomobject]@{ProcessId=[int]$p.Id;ProcessName=$p.ProcessName;Title=$(if($parts.Length -gt 2){$parts.Substring(2)}else{''});WorkingSet=[int64]$p.WorkingSet64;Detected=$true}) }
            } catch {}
        }
        foreach($h in $hits){ Add-Member -InputObject $h -NotePropertyName Path -NotePropertyValue ([string](Get-GameImagePath -ProcessId ([int]$h.ProcessId))) }
        $hits=@(Select-CountedGames -Hits $hits.ToArray() -NotGames $(if($Config.Contains('NotGames')){ $Config['NotGames'] }else{ @() }))
        if(-not $hits.Count){ $script:GameFront=@{} }
        if($hits.Count){
            $fg=0; try{ $fg=[YumRamFullScreen]::FrontPid() }catch{}
            $idle=Update-GameFront -Hits $hits -ForegroundPid $fg -ForegroundPath $(if($fg -gt 0){ [string](Get-GameImagePath -ProcessId $fg) }else{ '' }) -FullScreen (Test-ForegroundFullScreen)
            $pids=[int[]]@($hits | ForEach-Object { [int]$_.ProcessId })   # every running game, for leaving them alone
            $scores=[double[]]@($hits | ForEach-Object { [double]$_.FrontScore })   # in the same order
            $c=Select-GameHit -Hits $hits -ForegroundPid $fg
            # Q-019 (CEO, 22 Dec 2026): "Detect games automatically" is off. A game YUMRAM knows by name is not "detected": only
            # its process number is passed on (QuietPid), so it isn't trimmed or disturbed. Its name never leaves this place.
            if($null -ne $c -and -not $byFolder){ return [pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false;QuietPid=[int]$c.ProcessId;Pids=$pids;Idle=$idle} }
            # 5.28.9 (CEO, #78): Local = an Unreal "-Shipping" program found only by its name (no store library title) - it is
            # tracked on this PC but never shared. Update-YumGameState (Core\Games.ps1) makes the final choice: shared only
            # with a store library title or when YUMRAM knows the game.
            if($null -ne $c){ return [pscustomobject]@{ProcessId=[int]$c.ProcessId;ProcessName=[string]$c.ProcessName;Title=[string]$c.Title;Detected=$true;Local=([string]::IsNullOrWhiteSpace([string]$c.Title) -and [string]$c.ProcessName -match '(?i)-(Win64|WinGDK)-Shipping$');Pids=$pids;Idle=$idle;Scores=$scores;FrontScore=[double]$c.FrontScore;FrontAt=$c.FrontAt;Key=[string]$c.Key} }
        }
    } catch {}
    return [pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false}
}

try {
    if(-not ('YumRamNative' -as [type])){
        Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class YumRamNative {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Auto)] public class MEMORYSTATUSEX { public uint dwLength; public uint dwMemoryLoad; public ulong ullTotalPhys; public ulong ullAvailPhys; public ulong ullTotalPageFile; public ulong ullAvailPageFile; public ulong ullTotalVirtual; public ulong ullAvailVirtual; public ulong ullAvailExtendedVirtual; public MEMORYSTATUSEX(){dwLength=(uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));} }
 [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GlobalMemoryStatusEx([In,Out] MEMORYSTATUSEX lpBuffer);
}
"@
    }
    if(-not ('YumRamForegroundNative' -as [type])){
        Add-Type @"
using System; using System.Runtime.InteropServices;
public static class YumRamForegroundNative { [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId); }
"@
    }
    if(-not ('YumRamFullScreen' -as [type])){
        Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class YumRamFullScreen {
  [StructLayout(LayoutKind.Sequential)] struct Rect { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] struct MonitorInfo { public int Size; public Rect Monitor; public Rect Work; public uint Flags; }
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
  [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MonitorInfo i);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
  // The program in front. A Microsoft Store program's window belongs to a Windows program; its own part lies inside it.
  public static int FrontPid() {
    IntPtr h = GetForegroundWindow(); if (h == IntPtr.Zero) return 0;
    var c = new StringBuilder(64); GetClassName(h, c, c.Capacity);
    if (c.ToString() == "ApplicationFrameWindow") { IntPtr k = FindWindowEx(h, IntPtr.Zero, "Windows.UI.Core.CoreWindow", null); if (k != IntPtr.Zero) h = k; }
    uint p; GetWindowThreadProcessId(h, out p); return (int)p;
  }
  public static bool IsFullScreen() {
    IntPtr h = GetForegroundWindow(); if (h == IntPtr.Zero) return false;
    var c = new StringBuilder(64); GetClassName(h, c, c.Capacity); string n = c.ToString(); if (n == "Progman" || n == "WorkerW") return false;
    Rect r; if (!GetWindowRect(h, out r)) return false;
    var i = new MonitorInfo(); i.Size = Marshal.SizeOf(typeof(MonitorInfo)); if (!GetMonitorInfo(MonitorFromWindow(h, 2), ref i)) return false;
    return r.L <= i.Monitor.L && r.T <= i.Monitor.T && r.R >= i.Monitor.R && r.B >= i.Monitor.B;
  }
}
"@
    }
} catch { Fail-Worker $_.Exception }

if($Mode -eq 'Core'){
    $cpuCounter=$null
    try { $cpuCounter=New-Object System.Diagnostics.PerformanceCounter('Processor','% Processor Time','_Total'); [void]$cpuCounter.NextValue() } catch { $cpuCounter=$null }
    $cpu=0.0
    $lastCpu=Get-Date
    $nextCpu=(Get-Date).AddSeconds(1.0)
    # 5.11: CPU card on the Overview - effective clock speed (base MHz x '% Processor Performance', the
    # value Task Manager shows as Speed), processes and threads. Same once-a-second cadence as CPU %.
    $perfCounter=$null;$procCounter=$null;$threadCounter=$null;$baseMHz=0.0
    try{ $perfCounter=New-Object System.Diagnostics.PerformanceCounter('Processor Information','% Processor Performance','_Total'); [void]$perfCounter.NextValue() }catch{ $perfCounter=$null }
    try{ $procCounter=New-Object System.Diagnostics.PerformanceCounter('System','Processes'); $threadCounter=New-Object System.Diagnostics.PerformanceCounter('System','Threads') }catch{}
    try{ $baseMHz=[double](Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1).MaxClockSpeed }catch{}
    while(-not $StopEvent.IsSet){
        try {
            $memory=Get-MemoryFast
            if($null -eq $memory){ throw 'Memory sample unavailable' }
            $now=Get-Date
            if($cpuCounter -and $now -ge $nextCpu){
                $cpu=[math]::Round([double]$cpuCounter.NextValue(),1); $nextCpu=$now.AddSeconds(1.0)
                try{ if($perfCounter -and $baseMHz -gt 0){ $Cache['CpuMHz']=[math]::Round($baseMHz*[double]$perfCounter.NextValue()/100.0,0); $Cache['CpuBaseMHz']=$baseMHz } }catch{}
                try{ if($procCounter){ $Cache['Processes']=[int]$procCounter.NextValue(); $Cache['Threads']=[int]$threadCounter.NextValue() } }catch{}
            }
            Publish-Core -Memory $memory -CPU $cpu
        } catch { Fail-Worker $_.Exception }
        Start-Sleep -Milliseconds ([int][math]::Max(50,([double]$Config.TelemetryIntervalSeconds*1000)))
    }
} elseif($Mode -eq 'Watch'){
    # Q-019: Automatic care is off - only look for a game, every 5 seconds (or the longer interval set in Settings). Memory
    # is read at every look; memory and processor every 2 seconds while a game runs, because a game session needs them. No
    # graphics reading.
    $cpuCounter=$null; $cpu=0.0; $fg=0; $lastLook=Get-Date '2000-01-01'
    $game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Title='';Detected=$false;Local=$false}
    while(-not $StopEvent.IsSet){
        $every=5.0
        try {
            try{ $every=[math]::Max(5.0,[double]$Config.GameDetectionIntervalSeconds) }catch{}
            $now=Get-Date; $looked=$false
            if(($now-$lastLook).TotalSeconds -ge $every){ $game=Get-GameSnapshot; $fg=Get-ForegroundPid; $lastLook=$now; $looked=$true }
            if([bool]$game.Detected){
                if($null -eq $cpuCounter){
                    try{ $cpuCounter=New-Object System.Diagnostics.PerformanceCounter('Processor','% Processor Time','_Total'); [void]$cpuCounter.NextValue() }catch{ $cpuCounter=$null }
                } else { $cpu=[math]::Round([double]$cpuCounter.NextValue(),1) }
                Publish-Watch -Memory (Get-MemoryFast) -CPU $cpu -Game $game -ForegroundPid $fg -Looked:$looked -At $now
            } elseif($looked){
                if($null -ne $cpuCounter){ try{$cpuCounter.Dispose()}catch{}; $cpuCounter=$null }
                $cpu=0.0
                Publish-Watch -Memory (Get-MemoryFast) -CPU 0.0 -Game $game -ForegroundPid $fg -Looked:$true -At $now   # memory too: the last reading of a game that closed must not stay (a false "RAM is low")
            }
        } catch { Fail-Worker $_.Exception }
        $wait=if([bool]$game.Detected){2000}else{[int][math]::Max(250,1000*($every-((Get-Date)-$lastLook).TotalSeconds))}
        [void]$StopEvent.Wait($wait)
    }
    if($null -ne $cpuCounter){ try{$cpuCounter.Dispose()}catch{} }
} else {
    $lastGpu=Get-Date '2000-01-01'; $lastGame=Get-Date '2000-01-01'; $gpu=0.0; $game=[pscustomobject]@{ProcessId=0;ProcessName=$null;Detected=$false}; $fg=0
    # 5.3.1: Get-Counter '\GPU Engine(*)\...' cost ~1.4 s of CPU per call (about half a core at a
    # 3 s interval). Read the category directly and compute utilization from two raw samples
    # (~0.25 s CPU), and never sample more often than every 5 s.
    $gpuCategory=$null; try{$gpuCategory=New-Object System.Diagnostics.PerformanceCounterCategory('GPU Engine')}catch{}
    $gpuPrev=@{}
    $gpuInterval=[math]::Max(5.0,[double]$Config.GPUIntervalSeconds)
    while(-not $StopEvent.IsSet){
        try {
            $now=Get-Date; $gpuSampled=$false; $gameSampled=$false
            # 5.8.1: GPU % is display-only and the costliest sample; skip it unless the Overview is on screen.
            $uiWantsGpu=$true;try{if($Cache.ContainsKey('UiWantsGpu')){$uiWantsGpu=[bool]$Cache['UiWantsGpu']}}catch{}
            if($null -ne $gpuCategory -and $uiWantsGpu -and ($now-$lastGpu).TotalSeconds -ge $gpuInterval){
                try {
                    $data=$gpuCategory.ReadCategory()['Utilization Percentage']
                    $engineTotals=@{}
                    $next=@{}
                    foreach($key in $data.Keys){
                        $name=[string]$key
                        if($name -notmatch 'engtype_3D$'){continue}
                        $sample=$data[$key].Sample
                        $next[$name]=$sample
                        if($gpuPrev.ContainsKey($name)){
                            $value=[System.Diagnostics.CounterSample]::Calculate($gpuPrev[$name],$sample)
                            $engine=if($name -match '(luid_.*)$'){$Matches[1]}else{$name}
                            if(-not $engineTotals.ContainsKey($engine)){$engineTotals[$engine]=0.0}
                            $engineTotals[$engine]+=[double]$value
                        }
                    }
                    $gpuPrev=$next
                    $max=0.0; foreach($v in $engineTotals.Values){ if($v -gt $max){$max=$v} }
                    $gpu=[math]::Round([math]::Min(100,$max),1)
                } catch { $gpu=0.0 }
                $lastGpu=$now; $gpuSampled=$true
            }
            if(($now-$lastGame).TotalSeconds -ge [double]$Config.GameDetectionIntervalSeconds){ $game=Get-GameSnapshot; $fg=Get-ForegroundPid; $lastGame=$now; $gameSampled=$true }
            Publish-Aux -Gpu $gpu -Game $game -ForegroundPid $fg -GpuSampled:$gpuSampled -GameSampled:$gameSampled
        } catch { Fail-Worker $_.Exception }
        [void]$StopEvent.Wait(250)
    }
}
