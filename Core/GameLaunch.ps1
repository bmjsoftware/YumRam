#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #12): "Play with YUMRAM" - prepare memory, then start the game.
#
# Only a game started from here (the Play button or its desktop shortcut, YUMRAM.exe --play "<name>") is prepared
# BEFORE it starts. A game started anywhere else is only noticed once it runs; that is called post-start detection
# and never a preparation. Launcher shortcuts (Steam, Epic, Battle.net ...) are never rewritten.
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

function New-YumGameShortcut {
    # A desktop shortcut "<name> (prepared by YUMRAM)" -> YUMRAM.exe --play "<name>", with the game's own icon.
    param([Parameter(Mandatory)]$Game)
    # The protected (no-prompt) copy keeps the user-facing YUMRAM.exe in the data folder, which the user can write to.
    $exe=[IO.Path]::Combine([string]$script:Yum.ConfigDirectory,'YUMRAM.exe');   # the program itself (not a settings file)
    if(-not (Test-Path -LiteralPath $exe)){ $exe=Join-Path ([string]$script:Yum.Root) 'YUMRAM.exe' }
    if(-not (Test-Path -LiteralPath $exe)){ throw 'YUMRAM.exe was not found next to YUMRAM (a development copy?).' }
    $desk=[Environment]::GetFolderPath('Desktop')
    $lnk=Join-Path $desk ('{0} (prepared by YUMRAM).lnk' -f $Game.Name)
    $sh=New-Object -ComObject WScript.Shell
    try{
        $s=$sh.CreateShortcut($lnk); $s.TargetPath=$exe; $s.Arguments=('--play "{0}"' -f $Game.Name); $s.WorkingDirectory=[string]$script:Yum.Root
        $s.IconLocation=$(if($Game.Target -match '\.exe$' -and (Test-Path -LiteralPath $Game.Target)){ '{0},0' -f $Game.Target }else{ '{0},0' -f $exe })
        $s.Description=('Frees memory from idle programs, then starts {0}.' -f $Game.Name); $s.Save()
    } finally { try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{} }
    return $lnk
}
