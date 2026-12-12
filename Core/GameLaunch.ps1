#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #12): "Play with YUMRAM" - prepare memory, then start the game.
#
# Only a game started from here (the Play button or its desktop shortcut, YUMRAM.exe --play "<name>") is prepared
# BEFORE it starts. A game started anywhere else is only noticed once it runs; that is called post-start detection
# and never a preparation. Launcher programs are never changed; 5.28.7: "Put a shortcut on my desktop" swaps the game's own
# desktop shortcut for one that starts it through YUMRAM (same name and picture) and keeps the original to put back.
#
# Order: check the launch target -> Game preparation (Invoke-YumMemoryReclaim -Mode GamePrep on the controller worker,
# idle programs only, partial trims, no global memory operations) -> start the game. The preparation has a time
# budget and fails open: if it is busy, fails or takes too long, the game starts anyway. Never twice: no preparation
# while a game already runs, and none after the game has started.

$script:YumGameLaunchSchemes=@('steam','com.epicgames.launcher','battlenet','uplay','ubisoft','origin','origin2','eadesktop','goggalaxy','riotclient','xbox','ms-xbl-3d8b930f','itchio','heroic')
# The launcher program a link starts through: kept ready during preparation.
$script:YumGameLaunchLaunchers=@{steam='steam';'com.epicgames.launcher'='epicgameslauncher';battlenet='battle.net';uplay='upc';ubisoft='upc';origin='origin';origin2='origin';eadesktop='eadesktop';goggalaxy='galaxyclient';riotclient='riotclientservices'}
$script:YumGameLaunchApi=@{
    Start={ param($Game,[hashtable]$Check) Start-YumGameLaunchProcess -Game $Game -Check $Check }
    Request={ param([string[]]$Protect,[int]$Budget) $script:Yum['GamePrepRequest']=@{Protect=@($Protect);Budget=$Budget}; Request-YumMemoryReclaim -Mode GamePrep }
    Busy={ Test-YumReclaimBusy }
    GameRunning={ $s=$null; try{$s=Get-YumSnapshotCopy}catch{}; [bool]($s -and $s.Game -and $s.Game.Detected) }
    # 5.28.6 (GitHub #40): the desktop shortcut runs while YUMRAM sits in the tray, where the toast and footer are
    # inside the hidden window - so a problem ("not in Play with YUMRAM any more") went unseen. Hidden: a tray notice.
    Notify={ param([string]$Text) if(-not (Test-YumMainWindowShowing)){ try{ Show-YumTrayNotice -Title 'Play with YUMRAM' -Text $Text }catch{} }; try{ Show-YumToast -Text $Text }catch{}; try{ Set-YumFooter (' '+$Text) }catch{} }
}

function Test-YumMainWindowShowing {
    # True when the main window is on screen (not hidden in the tray, not minimized).
    try{ $w=$script:Yum.Window; return ($null -ne $w -and [bool]$w.IsVisible -and $w.WindowState -ne [System.Windows.WindowState]::Minimized) }catch{ return $false }
}

function Get-YumGameLaunchPath { Join-Path ([string]$script:Yum.ConfigDirectory) 'game-launches.json' }

function Test-YumGameLaunchTarget {
    # Is this a launch method YUMRAM can use? A program (.exe), a shortcut (.lnk / .url) or a launcher link
    # (steam://rungameid/...). Returns @{Ok;Kind;Reason;Scheme}.
    param([string]$Target)
    $t=([string]$Target).Trim().Trim('"')
    if(-not $t){ return @{Ok=$false;Kind='';Reason='Pick the game''s program, its shortcut or its launcher link.';Scheme=''} }
    $m=[regex]::Match($t,'^(?<s>[A-Za-z][A-Za-z0-9.+\-]*)://')
    if($m.Success){
        $s=$m.Groups['s'].Value.ToLowerInvariant()
        if($s -notin $script:YumGameLaunchSchemes){ return @{Ok=$false;Kind='Link';Reason=('"{0}://" is not a game launcher link YUMRAM knows. Use the game''s shortcut instead.' -f $s);Scheme=$s} }
        $reg=$false; try{ $reg=($null -ne (Get-ItemProperty -LiteralPath ('Registry::HKEY_CLASSES_ROOT\'+$s) -Name 'URL Protocol' -ErrorAction Stop)) }catch{}
        if(-not $reg){ return @{Ok=$false;Kind='Link';Reason=('The launcher for "{0}://" links is not installed on this PC.' -f $s);Scheme=$s} }
        return @{Ok=$true;Kind='Link';Reason='';Scheme=$s}
    }
    if($t -match '[\r\n]'){ return @{Ok=$false;Kind='';Reason='The target has a line break in it.';Scheme=''} }
    $ext=[IO.Path]::GetExtension($t).ToLowerInvariant()
    if($ext -notin '.exe','.lnk','.url'){ return @{Ok=$false;Kind='';Reason='Pick a program (.exe), a shortcut (.lnk / .url) or a launcher link such as steam://rungameid/...';Scheme=''} }
    if(-not [IO.File]::Exists($t)){ return @{Ok=$false;Kind='';Reason=('{0} is not there any more (moved or uninstalled?).' -f $t);Scheme=''} }
    return @{Ok=$true;Kind=$(if($ext -eq '.exe'){'Program'}else{'Shortcut'});Reason='';Scheme=''}
}

function ConvertTo-YumGameLaunch {
    # Checks one entry (from the window or an edited file); throws a plain-language message when it is not usable.
    param($In)
    $get={ param($n,$d) if($null -ne $In -and $null -ne $In.PSObject.Properties[$n] -and $null -ne $In.$n){ $In.$n }else{ $d } }
    $name=([string](& $get 'Name' '')).Trim()
    if(-not $name){ throw 'Give the game a name.' }
    if($name.Length -gt 60 -or $name -match '["\r\n\\/:*?<>|]'){ throw 'Use a short name without " \ / : * ? < > |.' }
    $target=([string](& $get 'Target' '')).Trim().Trim('"')
    $args1=([string](& $get 'Arguments' '')).Trim()
    if($args1.Length -gt 1024 -or $args1 -match '[\r\n]'){ throw 'The extra options are too long or have a line break.' }
    $exe=([string](& $get 'GameExe' '')).Trim()
    if($exe -and $exe -notmatch '^[\w .\-()]+\.exe$'){ throw 'The game program must be a file name such as game.exe.' }
    if(-not $exe -and $target -match '\.exe$'){ $exe=[IO.Path]::GetFileName($target) }
    return [pscustomobject]([ordered]@{Name=$name;Target=$target;Arguments=$args1;GameExe=$exe;Prepare=[bool](& $get 'Prepare' $true)})
}

function Get-YumGameLaunches {
    $p=Get-YumGameLaunchPath
    if(-not (Test-Path -LiteralPath $p)){ return @() }
    try{ $d=Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json }catch{ try{Write-YumLog ('Play with YUMRAM: {0} could not be read and was ignored.' -f $p)}catch{}; return @() }
    $out=@(); foreach($g in @($d.Games)){ try{ $out+=ConvertTo-YumGameLaunch $g }catch{} }
    return $out
}

function Save-YumGameLaunches {
    param([object[]]$Games)
    $clean=@($Games | ForEach-Object { ConvertTo-YumGameLaunch $_ })
    $names=@($clean | ForEach-Object { $_.Name.ToLowerInvariant() }); if(@($names | Select-Object -Unique).Count -ne $names.Count){ throw 'Two games have the same name.' }
    ConvertTo-Json -InputObject ([ordered]@{Schema=1;Games=@($clean)}) -Depth 4 | Set-Content -LiteralPath (Get-YumGameLaunchPath) -Encoding UTF8
}

function Start-YumGameLaunchProcess {
    # Starts the game with the signed-in user's normal rights, never YUMRAM's administrator rights.
    param($Game,[hashtable]$Check)
    $elev=$false; try{ $elev=[bool](Test-YumIsElevated) }catch{}
    if($Check.Kind -eq 'Program'){
        $dir=Split-Path -Parent $Game.Target
        if($elev){ [void](Start-YumAsDesktopUser -File $Game.Target -Arguments $Game.Arguments -WorkingDirectory $dir) }
        elseif($Game.Arguments){ Start-Process -FilePath $Game.Target -ArgumentList $Game.Arguments -WorkingDirectory $dir }else{ Start-Process -FilePath $Game.Target -WorkingDirectory $dir }
    } else {
        # A shortcut or a launcher link opens the way a double-click does (Explorer hands it to the launcher).
        if($elev){ [void](Start-YumAsDesktopUser -File (Join-Path $env:WINDIR 'explorer.exe') -Arguments ('"{0}"' -f $Game.Target)) }else{ Start-Process -FilePath $Game.Target }
    }
}

function Start-YumPreparedGame {
    # The Play button. Returns @{Started;Prepared;Text}: Started=$false only when the target is not usable.
    param([Parameter(Mandatory)]$Game,[int]$BudgetSeconds=8)
    $api=$script:YumGameLaunchApi
    $chk=Test-YumGameLaunchTarget -Target $Game.Target
    if(-not $chk.Ok){ return @{Started=$false;Prepared=$false;Text=$chk.Reason} }
    if($null -ne $script:Yum['PendingPlay']){ return @{Started=$false;Prepared=$false;Text=('{0} is already starting.' -f $script:Yum['PendingPlay'].Game.Name)} }
    $why=''
    if(-not [bool]$Game.Prepare){ $why='Started without preparation (turned off for this game).' }
    elseif(& $api.GameRunning){ $why='A game is already running, so YUMRAM did not prepare again.' }
    elseif(& $api.Busy){ $why='Other RAM work was running, so the game started without preparation.' }
    if(-not $why){
        $protect=@(); if($Game.GameExe){ $protect+=$Game.GameExe }
        if($chk.Scheme -and $script:YumGameLaunchLaunchers.ContainsKey($chk.Scheme)){ $protect+=$script:YumGameLaunchLaunchers[$chk.Scheme] }
        $ok=$false; try{ $ok=[bool](& $api.Request $protect $BudgetSeconds) }catch{}
        if($ok){
            $script:Yum['PendingPlay']=@{Game=$Game;Check=$chk;Requested=[datetime]::UtcNow;Budget=$BudgetSeconds;Seen=$false}
            try{ Write-YumLog ('Play with YUMRAM: preparing memory for {0} (at most {1} s), then starting it.' -f $Game.Name,$BudgetSeconds) }catch{}
            & $api.Notify ('Preparing memory for {0}…' -f $Game.Name)
            return @{Started=$true;Prepared=$true;Text=('Preparing memory, then starting {0}.' -f $Game.Name)}
        }
        $why='Other RAM work was running, so the game started without preparation.'
    }
    try{ & $api.Start $Game $chk }catch{ return @{Started=$false;Prepared=$false;Text=('{0} could not be started: {1}' -f $Game.Name,$_.Exception.Message)} }
    try{ Write-YumLog ('Play with YUMRAM: started {0}. {1}' -f $Game.Name,$why) }catch{}
    & $api.Notify ('Started {0}. {1}' -f $Game.Name,$why)
    return @{Started=$true;Prepared=$false;Text=('Started {0}. {1}' -f $Game.Name,$why)}
}

function Update-YumPendingPlay {
    # Window timer: starts the game as soon as its preparation is done, or when the time budget (+4 s) is used up -
    # whatever happens to the preparation, the game starts.
    $pp=$script:Yum['PendingPlay']; if($null -eq $pp){ return }
    $api=$script:YumGameLaunchApi
    $age=([datetime]::UtcNow-[datetime]$pp.Requested).TotalSeconds
    $busy=$true; try{ $busy=[bool](& $api.Busy) }catch{ $busy=$false }
    if($busy -and $age -lt ([int]$pp.Budget+4)){ return }
    $script:Yum['PendingPlay']=$null
    $note=$(if($busy){'Preparation took too long, so the game started anyway.'}else{ $r=$script:Yum.LastReclaim; if($r -and [string]$r.Mode -eq 'GamePrep' -and $r.PSObject.Properties['WorkingSetReducedMB']){ ('Took {0:N0} MB back from idle programs first.' -f [double]$r.WorkingSetReducedMB) }else{ 'Memory was already in good shape.' } })
    try{ & $api.Start $pp.Game $pp.Check }catch{ & $api.Notify ('{0} could not be started: {1}' -f $pp.Game.Name,$_.Exception.Message); return }
    try{ Write-YumLog ('Play with YUMRAM: started {0}. {1}' -f $pp.Game.Name,$note) }catch{}
    & $api.Notify ('Started {0}. {1}' -f $pp.Game.Name,$note)
}

function Invoke-YumPlayRequests {
    # Window timer: YUMRAM.exe --play "<name>" (the desktop shortcut) leaves the name in play-request.txt.
    try{
        $req=Join-Path ([string]$script:Yum.ConfigDirectory) 'play-request.txt'
        if(-not [IO.File]::Exists($req)){ return }
        $names=@([IO.File]::ReadAllLines($req) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        Remove-Item -LiteralPath $req -Force -ErrorAction SilentlyContinue
        if(-not $names.Count){ return }
        $n=[string]$names[-1]
        $g=@(Get-YumGameLaunches | Where-Object { $_.Name -eq $n })
        if(-not $g.Count){ & $script:YumGameLaunchApi.Notify ('"{0}" is not in Play with YUMRAM any more.' -f $n); return }
        $r=Start-YumPreparedGame -Game $g[0]
        if(-not $r.Started){ & $script:YumGameLaunchApi.Notify $r.Text }
    }catch{ try{ Write-YumLogException -Context 'Play request failed' -Exception $_.Exception }catch{} }
}

function Get-YumGameShortcutExe {
    # The protected (no-prompt) copy keeps the user-facing YUMRAM.exe in the data folder, which the user can write to.
    $exe=[IO.Path]::Combine([string]$script:Yum.ConfigDirectory,'YUMRAM.exe');   # the program itself (not a settings file)
    if(-not (Test-Path -LiteralPath $exe)){ $exe=Join-Path ([string]$script:Yum.Root) 'YUMRAM.exe' }
    if(-not (Test-Path -LiteralPath $exe)){ throw 'YUMRAM.exe was not found next to YUMRAM (a development copy?).' }
    return $exe
}

function Get-YumGameDesktopFolders {
    # Your desktop and the everyone desktop, each with the folder its replaced shortcuts are kept in. The uninstaller
    # (Launcher\YumramLauncher.cs RemoveGameShortcuts) reads the same "Game shortcuts\Desktop | Public desktop" names.
    if($script:Yum['TestGameDesktops']){ return @($script:Yum['TestGameDesktops']) }   # tests: temporary folders, never your desktop
    $base=Join-Path ([string]$script:Yum.ConfigDirectory) 'Game shortcuts'
    $out=@()
    foreach($d in @(@([Environment]::GetFolderPath('Desktop'),'Desktop'),@([Environment]::GetFolderPath('CommonDesktopDirectory'),'Public desktop'))){
        if($d[0] -and [IO.Directory]::Exists($d[0])){ $out+=[pscustomobject]@{Path=$d[0];Backup=(Join-Path $base $d[1])} }
    }
    return $out
}

function Get-YumShortcutInfo {
    # What a .lnk or .url starts, and its picture ("file,index"). $null when it cannot be read.
    param([string]$Path,$Shell)
    try{
        if($Path -match '\.url$'){
            $h=[ordered]@{Target='';Arguments='';Url='';Icon=''}; $file=''; $idx=0
            foreach($l in [IO.File]::ReadAllLines($Path)){
                if($l -match '^\s*URL\s*=\s*(.+)$'){ $h.Url=$Matches[1].Trim() }
                elseif($l -match '^\s*IconFile\s*=\s*(.+)$'){ $file=$Matches[1].Trim() }
                elseif($l -match '^\s*IconIndex\s*=\s*(-?\d+)'){ $idx=[int]$Matches[1] }
            }
            if($file -and [IO.File]::Exists($file)){ $h.Icon=('{0},{1}' -f $file,$idx) }
            return [pscustomobject]$h
        }
        if($Path -notmatch '\.lnk$' -or -not [IO.File]::Exists($Path)){ return $null }
        $s=$Shell.CreateShortcut($Path)
        $icon=[string]$s.IconLocation; $file=($icon -replace ',-?\d+$','').Trim()
        if(-not $file -or -not [IO.File]::Exists([Environment]::ExpandEnvironmentVariables($file))){ $icon=$(if($s.TargetPath -and [IO.File]::Exists($s.TargetPath)){ '{0},0' -f $s.TargetPath }else{ '' }) }
        return [pscustomobject]@{Target=[string]$s.TargetPath;Arguments=[string]$s.Arguments;Url='';Icon=$icon}
    }catch{ return $null }
}

function Get-YumSteamGameForTarget {
    # 5.28.8: which Steam game a game entry is - from a steam://rungameid/<id> link, a Steam desktop shortcut (.url),
    # or a program inside a Steam library's steamapps\common\<game folder>. Returns @{AppId;Name;Folder} or $null.
    param([string]$Target,$Shell)
    $t=([string]$Target).Trim().Trim('"'); if(-not $t){ return $null }
    $id=''; $exeTarget=''
    try{
        if($t -match '(?i)\.url$' -and [IO.File]::Exists($t)){ foreach($l in [IO.File]::ReadAllLines($t)){ if($l -match '^\s*URL\s*=\s*(.+)$'){ $t=$Matches[1].Trim(); break } } }
        elseif($t -match '(?i)\.lnk$' -and [IO.File]::Exists($t) -and $null -ne $Shell){ $s=$Shell.CreateShortcut($t); $t=[string]$s.TargetPath; if(-not $t){ return $null } }
    }catch{ return $null }
    if($t -match '(?i)^steam://(?:rungameid|run|launch)/(\d+)'){ $id=$Matches[1] }
    elseif($t -match '(?i)\.exe$'){ $exeTarget=$t }
    else{ return $null }
    foreach($lib in @(Get-YumSteamLibraries)){
        $apps=[IO.Path]::Combine($lib,'steamapps'); $common=[IO.Path]::Combine($apps,'common')
        $inDir=''
        if($exeTarget){
            if(-not $exeTarget.StartsWith($common+'\',[StringComparison]::OrdinalIgnoreCase)){ continue }
            $inDir=($exeTarget.Substring($common.Length+1) -split '\\')[0]
        }
        $acfs=@(); try{ $acfs=@([IO.Directory]::GetFiles($apps,$(if($id){'appmanifest_{0}.acf' -f $id}else{'appmanifest_*.acf'}))) }catch{}
        foreach($acf in $acfs){
            $txt=''; try{ $txt=[IO.File]::ReadAllText($acf) }catch{ continue }
            $dir=[regex]::Match($txt,'"installdir"\s+"([^"]+)"').Groups[1].Value; if(-not $dir){ continue }
            if($inDir -and $dir -ine $inDir){ continue }
            $folder=[IO.Path]::Combine($common,$dir)
            return @{AppId=[regex]::Match([IO.Path]::GetFileName($acf),'\d+').Value;Name=[regex]::Match($txt,'"name"\s+"([^"]+)"').Groups[1].Value;Folder=$(if([IO.Directory]::Exists($folder)){$folder}else{''})}
        }
    }
    if($id){ return @{AppId=$id;Name='';Folder=''} }   # a Steam link whose game is not installed (or on a drive that is not there)
    return $null
}

function Find-YumGameMainExe {
    # 5.28.8: the program that really runs in a game folder: an Unreal game's "<name>-Win64-Shipping.exe", else a
    # Unity game's program (the one with "<name>_Data" beside it), else the biggest program in the folder itself, else
    # the biggest one below it. Crash reporters, installers, anti-cheat, online-service starters (Epic's
    # EOSBootstrapper), editors and servers are never it. '' when there is none.
    param([string]$Folder)
    if(-not $Folder -or -not [IO.Directory]::Exists($Folder)){ return '' }
    $skip='(?i)crash|unins|setup|install|redist|dxsetup|directx|dotnet|prereq|helper|report|easyanticheat|eac_|battleye|beservice|be_service|eosbootstrap|bootstrapper|eossdk|epiconlineservices|cefprocess|webhelper|updater|patcher|uploader|benchmark|server|editor|python|java'
    $all=New-Object System.Collections.Generic.List[IO.FileInfo]
    $todo=New-Object System.Collections.Generic.Queue[object]; $todo.Enqueue(@($Folder,0))
    while($todo.Count -and $all.Count -lt 400){
        $cur=$todo.Dequeue()
        try{ foreach($f in [IO.Directory]::GetFiles([string]$cur[0],'*.exe')){ $fi=New-Object IO.FileInfo $f; if($fi.Name -notmatch $skip -and $fi.Name -match '^[\w .\-()]+\.exe$'){ $all.Add($fi) } } }catch{}
        if([int]$cur[1] -lt 4){ try{ foreach($d in [IO.Directory]::GetDirectories([string]$cur[0])){ $todo.Enqueue(@($d,([int]$cur[1]+1))) } }catch{} }
    }
    if(-not $all.Count){ return '' }
    $ship=@($all | Where-Object { $_.Name -match '(?i)-Win64-Shipping\.exe$' } | Sort-Object Length -Descending)
    if($ship.Count){ return $ship[0].Name }
    $unity=@($all | Where-Object { [IO.Directory]::Exists([IO.Path]::Combine($_.DirectoryName,[IO.Path]::GetFileNameWithoutExtension($_.Name)+'_Data')) } | Sort-Object { $_.DirectoryName.Length })
    if($unity.Count){ return $unity[0].Name }
    $top=@($all | Where-Object { [string]::Equals($_.DirectoryName.TrimEnd('\'),$Folder.TrimEnd('\'),[StringComparison]::OrdinalIgnoreCase) } | Sort-Object Length -Descending)
    if($top.Count){ return $top[0].Name }
    return @($all | Sort-Object Length -Descending)[0].Name
}

function Test-YumPlayShortcut {
    # Is this one of YUMRAM's own "--play" shortcuts (for this game, when -Name is given)?
    param($Info,[string]$Name='')
    if($null -eq $Info -or [IO.Path]::GetFileName([string]$Info.Target) -ine 'YUMRAM.exe'){ return $false }
    if(-not $Name){ return ([string]$Info.Arguments -match '--play') }
    return ([string]$Info.Arguments -eq ('--play "{0}"' -f $Name))
}

function Test-YumGameShortcutMatch {
    # 5.28.7 (GitHub #50): does this desktop shortcut start exactly this game? Same program AND same arguments (a
    # launcher shared by several games is told apart by its arguments), the same .lnk/.url the game was added with,
    # or the game's own program inside the game's own folder. A shortcut to another folder's "Launcher.exe" never counts.
    # 5.28.8: a Steam game is also found when it was added one way (its program in steamapps\common) and its desktop
    # shortcut is the other (steam://rungameid/<id>), or the other way round - $Steam is Get-YumSteamGameForTarget's answer.
    param($Info,$Game,$Want,$Steam)
    if($null -eq $Info){ return $false }
    $t=([string]$Game.Target).Trim().Trim('"'); $a=([string]$Game.Arguments).Trim(); $exe=[string]$Game.GameExe
    if($Info.Url){
        if($Info.Url -ieq $t -or ($null -ne $Want -and $Want.Url -and $Info.Url -ieq $Want.Url)){ return $true }
        return ($null -ne $Steam -and $Steam.AppId -and $Info.Url -match ('(?i)^steam://(?:rungameid|run|launch)/{0}(?:$|[/?])' -f [regex]::Escape([string]$Steam.AppId)))
    }
    if(-not $Info.Target){ return $false }
    $ia=([string]$Info.Arguments).Trim()
    if($null -ne $Steam -and $Steam.Folder -and $exe -and [IO.Path]::GetFileName($Info.Target) -ieq $exe -and -not $ia -and $Info.Target.StartsWith(([string]$Steam.Folder).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){ return $true }
    if($t -match '\.exe$' -and $Info.Target -ieq $t){ return ($ia -eq $a) }
    if($null -ne $Want -and $Want.Target -and $Info.Target -ieq $Want.Target){ return ($ia -eq ([string]$Want.Arguments).Trim()) }
    if($exe -and $t -match '\.exe$' -and [IO.Path]::GetFileName($Info.Target) -ieq $exe -and $ia -eq $a){
        $dir=[IO.Path]::GetDirectoryName($t)
        if($dir){ return $Info.Target.StartsWith($dir.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) }
    }
    return $false
}

function Find-YumGameDesktopShortcut {
    # 5.28.7: the game's own shortcut on a desktop - the one it was added with, or one that starts the same program
    # or launcher link. YUMRAM's own shortcuts are skipped. $null when there is none.
    param([Parameter(Mandatory)]$Game,$Shell)
    $t=([string]$Game.Target).Trim().Trim('"'); $exe=[string]$Game.GameExe
    $want=$null; if($t -match '\.(lnk|url)$' -and [IO.File]::Exists($t)){ $want=Get-YumShortcutInfo -Path $t -Shell $Shell }
    $steam=$null; try{ $steam=Get-YumSteamGameForTarget -Target $t -Shell $Shell }catch{}
    foreach($d in @(Get-YumGameDesktopFolders)){
        foreach($f in @([IO.Directory]::GetFiles($d.Path,'*.lnk'))+@([IO.Directory]::GetFiles($d.Path,'*.url'))){
            if([string]::Equals($f,$t,[StringComparison]::OrdinalIgnoreCase)){ return [pscustomobject]@{Path=$f;Folder=$d} }
            $i=Get-YumShortcutInfo -Path $f -Shell $Shell
            if($null -eq $i -or (Test-YumPlayShortcut -Info $i)){ continue }
            if(Test-YumGameShortcutMatch -Info $i -Game $Game -Want $want -Steam $steam){ return [pscustomobject]@{Path=$f;Folder=$d} }
        }
    }
    return $null
}

function Write-YumPlayShortcut {
    param([string]$Path,$Game,[string]$Exe,[string]$Icon,$Shell)
    $s=$Shell.CreateShortcut($Path); $s.TargetPath=$Exe; $s.Arguments=('--play "{0}"' -f $Game.Name); $s.WorkingDirectory=[string]$script:Yum.Root
    $s.IconLocation=$(if($Icon){ $Icon }else{ '{0},0' -f $Exe })
    $s.Description=('Frees memory from idle programs, then starts {0}.' -f $Game.Name); $s.Save()
}

function New-YumGameShortcut {
    # 5.28.7: the game's own desktop shortcut is swapped for one that starts it through YUMRAM (YUMRAM.exe --play
    # "<name>") - same name, same picture, same place - so the desktop does not get a second icon. The original is
    # kept in "<YUMRAM folder>\Game shortcuts" and put back when the game is removed here or YUMRAM is uninstalled.
    # No shortcut on the desktop: a new one named after the game, with the game's picture.
    # Returns @{Path; Replaced; NewTarget} - NewTarget is set when the game was started through the shortcut that was
    # swapped: it then starts through the kept original.
    param([Parameter(Mandatory)]$Game)
    $exe=Get-YumGameShortcutExe
    $desk=[string](@(Get-YumGameDesktopFolders)[0].Path)   # your own desktop
    $sh=New-Object -ComObject WScript.Shell
    try{
        # Already done (pressed again): keep that one.
        foreach($d in @(Get-YumGameDesktopFolders)){ foreach($f in @([IO.Directory]::GetFiles($d.Path,'*.lnk'))){ if(Test-YumPlayShortcut -Info (Get-YumShortcutInfo -Path $f -Shell $sh) -Name $Game.Name){ return [pscustomobject]@{Path=$f;Replaced=$false;NewTarget=''} } } }
        $found=Find-YumGameDesktopShortcut -Game $Game -Shell $sh
        $icon=''; $newTarget=''; $replaced=$false
        if($null -ne $found){
            $orig=$found.Path; $info=Get-YumShortcutInfo -Path $orig -Shell $sh; if($info){ $icon=[string]$info.Icon }
            [void][IO.Directory]::CreateDirectory($found.Folder.Backup)
            $backup=Join-Path $found.Folder.Backup ([IO.Path]::GetFileName($orig))
            [IO.File]::Copy($orig,$backup,$true)
            if([string]::Equals(([string]$Game.Target).Trim().Trim('"'),$orig,[StringComparison]::OrdinalIgnoreCase)){ $newTarget=$backup }
            $lnk=Join-Path $found.Folder.Path ([IO.Path]::GetFileNameWithoutExtension($orig)+'.lnk')
            $tmp=Join-Path $found.Folder.Path ('~{0}.yumram-new.lnk' -f [guid]::NewGuid().ToString('N').Substring(0,8))
            if(-not $icon -and $Game.Target -match '\.exe$' -and (Test-Path -LiteralPath $Game.Target)){ $icon=('{0},0' -f $Game.Target) }
            try{
                Write-YumPlayShortcut -Path $tmp -Game $Game -Exe $exe -Icon $icon -Shell $sh
                [IO.File]::Delete($orig); if([IO.File]::Exists($lnk)){ [IO.File]::Delete($lnk) }; [IO.File]::Move($tmp,$lnk)
                $replaced=$true
            }catch{
                try{ if([IO.File]::Exists($tmp)){ [IO.File]::Delete($tmp) } }catch{}
                if(-not [IO.File]::Exists($orig)){ try{ [IO.File]::Copy($backup,$orig) }catch{} }   # never leave the desktop without it
                # The everyone desktop needs administrator rights: then the new shortcut goes on your own desktop.
                if([string]::Equals($found.Folder.Path,$desk,[StringComparison]::OrdinalIgnoreCase)){ throw }
                try{ [IO.File]::Delete($backup) }catch{}
                $newTarget=''; $lnk=Join-Path $desk ([IO.Path]::GetFileNameWithoutExtension($orig)+'.lnk')
                Write-YumPlayShortcut -Path $lnk -Game $Game -Exe $exe -Icon $icon -Shell $sh
            }
        } else {
            $lnk=Join-Path $desk ('{0}.lnk' -f $Game.Name)
            if([IO.File]::Exists($lnk) -and -not (Test-YumPlayShortcut -Info (Get-YumShortcutInfo -Path $lnk -Shell $sh))){ $lnk=Join-Path $desk ('{0} (prepared by YUMRAM).lnk' -f $Game.Name) }
            if($Game.Target -match '\.exe$' -and (Test-Path -LiteralPath $Game.Target)){ $icon=('{0},0' -f $Game.Target) }
            Write-YumPlayShortcut -Path $lnk -Game $Game -Exe $exe -Icon $icon -Shell $sh
        }
        # A shortcut made by an older YUMRAM ("<name> (prepared by YUMRAM)") is not needed next to this one.
        $old=Join-Path $desk ('{0} (prepared by YUMRAM).lnk' -f $Game.Name)
        if(-not [string]::Equals($old,$lnk,[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($old) -and (Test-YumPlayShortcut -Info (Get-YumShortcutInfo -Path $old -Shell $sh) -Name $Game.Name)){ try{ [IO.File]::Delete($old) }catch{} }
        return [pscustomobject]@{Path=$lnk;Replaced=$replaced;NewTarget=$newTarget}
    } finally { try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{} }
}

function Rename-YumGamePlayShortcut {
    # 5.28.7 (GitHub #50): a game renamed in Play with YUMRAM keeps its desktop shortcut - it now starts the new name.
    # The file keeps its name (it is the game's own shortcut's name), except one YUMRAM named after the old name.
    param([Parameter(Mandatory)][string]$OldName,[Parameter(Mandatory)][string]$NewName)
    $sh=New-Object -ComObject WScript.Shell; $n=0
    try{
        foreach($d in @(Get-YumGameDesktopFolders)){
            foreach($f in @([IO.Directory]::GetFiles($d.Path,'*.lnk'))){
                if(-not (Test-YumPlayShortcut -Info (Get-YumShortcutInfo -Path $f -Shell $sh) -Name $OldName)){ continue }
                try{
                    $s=$sh.CreateShortcut($f); $s.Arguments=('--play "{0}"' -f $NewName); $s.Description=('Frees memory from idle programs, then starts {0}.' -f $NewName); $s.Save(); $n++
                    $stem=[IO.Path]::GetFileNameWithoutExtension($f)
                    $kept=@(); if([IO.Directory]::Exists($d.Backup)){ $kept=@([IO.Directory]::GetFiles($d.Backup,($stem+'.*'))) }
                    $to=Join-Path $d.Path ($NewName+'.lnk')
                    if($stem -ieq $OldName -and $kept.Count -eq 0 -and -not [IO.File]::Exists($to) -and $NewName.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -lt 0){ [IO.File]::Move($f,$to) }
                }catch{ try{ Write-YumLog ('Play with YUMRAM: {0} could not be renamed: {1}' -f $f,$_.Exception.Message) }catch{} }
            }
        }
    } finally { try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{} }
    return $n
}

function Restore-YumGameDesktopShortcut {
    # 5.28.7: when a game is removed from Play with YUMRAM: its YUMRAM shortcut goes, and the game's own shortcut that
    # it replaced comes back (same place). Returns how many were put back.
    # GitHub #50: with -Game, a kept original of this game also comes back when YUMRAM's shortcut was deleted by hand.
    param([Parameter(Mandatory)][string]$Name,$Game)
    $sh=New-Object -ComObject WScript.Shell; $back=0
    try{
        foreach($d in @(Get-YumGameDesktopFolders)){
            $kept=@{}; if([IO.Directory]::Exists($d.Backup)){ foreach($b in [IO.Directory]::GetFiles($d.Backup)){ $kept[[IO.Path]::GetFileNameWithoutExtension($b).ToLowerInvariant()]=$b } }
            foreach($f in @([IO.Directory]::GetFiles($d.Path,'*.lnk'))){
                if(-not (Test-YumPlayShortcut -Info (Get-YumShortcutInfo -Path $f -Shell $sh) -Name $Name)){ continue }
                try{
                    [IO.File]::Delete($f)
                    $k=[IO.Path]::GetFileNameWithoutExtension($f).ToLowerInvariant()
                    if($kept.ContainsKey($k)){ $to=Join-Path $d.Path ([IO.Path]::GetFileName($kept[$k])); if(-not [IO.File]::Exists($to)){ [IO.File]::Copy($kept[$k],$to) }; [IO.File]::Delete($kept[$k]); $back++ }
                }catch{ try{ Write-YumLog ('Play with YUMRAM: {0} could not be put back: {1}' -f $f,$_.Exception.Message) }catch{} }
            }
            if($null -ne $Game -and [IO.Directory]::Exists($d.Backup)){
                $t=([string]$Game.Target).Trim().Trim('"')
                $want=$null; if($t -match '\.(lnk|url)$' -and [IO.File]::Exists($t)){ $want=Get-YumShortcutInfo -Path $t -Shell $sh }
                foreach($b in @([IO.Directory]::GetFiles($d.Backup))){
                    if(-not ([string]::Equals($b,$t,[StringComparison]::OrdinalIgnoreCase) -or (Test-YumGameShortcutMatch -Info (Get-YumShortcutInfo -Path $b -Shell $sh) -Game $Game -Want $want))){ continue }
                    try{ $to=Join-Path $d.Path ([IO.Path]::GetFileName($b)); if(-not [IO.File]::Exists($to)){ [IO.File]::Copy($b,$to) }; [IO.File]::Delete($b); $back++ }
                    catch{ try{ Write-YumLog ('Play with YUMRAM: {0} could not be put back: {1}' -f $b,$_.Exception.Message) }catch{} }
                }
            }
        }
    } finally { try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{} }
    return $back
}
