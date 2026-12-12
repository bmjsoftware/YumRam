#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (GitHub #50): Play with YUMRAM's desktop shortcut swap. Only a shortcut that starts exactly this game is
# swapped (same program and arguments; a shared "Launcher.exe" in another folder is another game). A renamed game
# keeps its shortcut, and a kept original comes back even when YUMRAM's shortcut was deleted by hand.
# Temporary folders only - never the real desktop.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$tmp=Join-Path $env:TEMP ('yum-gamematch-'+[guid]::NewGuid().ToString('N').Substring(0,8))
# Windows stores shortcut targets in long form; GitHub's temp folder comes as a short 8.3 name (C:\Users\RUNNER~1\...),
# so the test folder is turned into its long form first, the way a shortcut reads it back.
[void][IO.Directory]::CreateDirectory($tmp)
$probeSh=New-Object -ComObject WScript.Shell; $probe=Join-Path $tmp 'probe.lnk'; $ps0=$probeSh.CreateShortcut($probe); $ps0.TargetPath=$tmp; $ps0.Save()
$tmp=[string]$probeSh.CreateShortcut($probe).TargetPath; [IO.File]::Delete((Join-Path $tmp 'probe.lnk'))
$d1=Join-Path $tmp 'Desktop'; $d2=Join-Path $tmp 'Public'; $kept=Join-Path $tmp 'kept'
foreach($d in $d1,$d2){ [void][IO.Directory]::CreateDirectory($d) }
$script:Yum['TestGameDesktops']=@([pscustomobject]@{Path=$d1;Backup=(Join-Path $kept 'Desktop')},[pscustomobject]@{Path=$d2;Backup=(Join-Path $kept 'Public desktop')})
$sh=New-Object -ComObject WScript.Shell
function New-Lnk([string]$Path,[string]$Target,[string]$Arguments=''){ $s=$sh.CreateShortcut($Path); $s.TargetPath=$Target; $s.Arguments=$Arguments; $s.Save() }
function Get-Count { @(Get-ChildItem -LiteralPath $d1).Count }
try{
    $ga=Join-Path $tmp 'GameA'; $gb=Join-Path $tmp 'GameB'; foreach($d in $ga,$gb){ [void][IO.Directory]::CreateDirectory($d); [IO.File]::WriteAllText((Join-Path $d 'Launcher.exe'),'stand-in, never run') }
    $la=Join-Path $ga 'Launcher.exe'; $lb=Join-Path $gb 'Launcher.exe'

    # 1. Another game's "Launcher.exe" (other folder) is never taken over.
    New-Lnk (Join-Path $d1 'Game B.lnk') $lb
    $a=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Game A';Target=$la;GameExe='Launcher.exe'})
    $r=New-YumGameShortcut -Game $a
    Assert-That (-not $r.Replaced -and $r.Path -eq (Join-Path $d1 'Game A.lnk')) 'Game A gets its own shortcut; Game B''s is left alone.'
    Assert-That ((Get-YumShortcutInfo -Path (Join-Path $d1 'Game B.lnk') -Shell $sh).Target -eq $lb) 'Game B still starts Game B.'
    [void](Restore-YumGameDesktopShortcut -Name 'Game A' -Game $a)

    # 2. Same launcher, different arguments: not the same game.
    New-Lnk (Join-Path $d1 'Launcher.lnk') $la
    $f=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Game F';Target=$la;Arguments='-game f'})
    $r=New-YumGameShortcut -Game $f
    Assert-That (-not $r.Replaced -and (Get-YumShortcutInfo -Path (Join-Path $d1 'Launcher.lnk') -Shell $sh).Target -eq $la) 'A plain Launcher.lnk is not taken by a game started with "-game f".'
    [void](Restore-YumGameDesktopShortcut -Name 'Game F' -Game $f)
    New-Lnk (Join-Path $d1 'Game F (mine).lnk') $la '-game f'
    $r=New-YumGameShortcut -Game $f
    Assert-That ($r.Replaced -and $r.Path -eq (Join-Path $d1 'Game F (mine).lnk')) 'The shortcut with the same arguments is the one swapped.'
    # The game's own program in its own folder (shortcut started without the full path match) still counts.
    $g=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Game G';Target=$lb;GameExe='Launcher.exe'})
    Assert-That (Test-YumGameShortcutMatch -Info ([pscustomobject]@{Target=$lb;Arguments='';Url='';Icon=''}) -Game $g -Want $null) 'The game''s own program matches.'
    Assert-That (-not (Test-YumGameShortcutMatch -Info ([pscustomobject]@{Target=$la;Arguments='';Url='';Icon=''}) -Game $g -Want $null)) 'The same file name in another folder does not.'

    # 3. Renamed: the shortcut follows; removing the game under its new name puts the original back.
    [void](Rename-YumGamePlayShortcut -OldName 'Game F' -NewName 'Game F Deluxe')
    Assert-That (Test-YumPlayShortcut -Info (Get-YumShortcutInfo -Path (Join-Path $d1 'Game F (mine).lnk') -Shell $sh) -Name 'Game F Deluxe') 'After a rename the shortcut starts the new name (same file, same name on the desktop).'
    $f2=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Game F Deluxe';Target=$la;Arguments='-game f'})
    $n=(Get-Count); $r=New-YumGameShortcut -Game $f2
    Assert-That ((Get-Count) -eq $n -and $r.Path -eq (Join-Path $d1 'Game F (mine).lnk')) 'Pressing Desktop shortcut again after a rename adds no second icon.'
    Assert-That ((Restore-YumGameDesktopShortcut -Name 'Game F Deluxe' -Game $f2) -eq 1 -and (Get-YumShortcutInfo -Path (Join-Path $d1 'Game F (mine).lnk') -Shell $sh).Arguments -eq '-game f') 'Removing it puts the original back.'
    # A shortcut YUMRAM named after the game takes the new name too.
    $h=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Hgame';Target=$lb;Arguments='-h'}); $r=New-YumGameShortcut -Game $h
    [void](Rename-YumGamePlayShortcut -OldName 'Hgame' -NewName 'H Game')
    Assert-That ([IO.File]::Exists((Join-Path $d1 'H Game.lnk')) -and -not [IO.File]::Exists((Join-Path $d1 'Hgame.lnk'))) 'YUMRAM''s own "<name>.lnk" is renamed with the game.'

    # 4. YUMRAM's shortcut deleted by hand: removing the game still puts the original back.
    New-Lnk (Join-Path $d1 'Kgame.lnk') $lb '-k'
    $k=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='K';Target=$lb;Arguments='-k'}); $r=New-YumGameShortcut -Game $k
    Assert-That ($r.Replaced) 'K swapped.'
    [IO.File]::Delete($r.Path)
    Assert-That ((Restore-YumGameDesktopShortcut -Name 'K' -Game $k) -eq 1 -and (Get-YumShortcutInfo -Path (Join-Path $d1 'Kgame.lnk') -Shell $sh).Arguments -eq '-k' -and @(Get-ChildItem -LiteralPath (Join-Path $kept 'Desktop')).Count -eq 0) 'The kept original comes back and nothing is left in the backup folder.'

    # 5. Steam (5.28.8): a game added by its program in steamapps\common is the same game as its Steam desktop
    # shortcut (steam://rungameid/<id>), and the other way round. The real program is found; another game's link is not
    # taken; a library on a drive that is not there is no error.
    $lib=Join-Path $tmp 'SteamLib'; $apps=Join-Path $lib 'steamapps'; $gf=Join-Path $apps 'common\Far Game'
    foreach($d in (Join-Path $gf 'Engine\Binaries\Win64'),(Join-Path $gf 'Far\Binaries\Win64')){ [void][IO.Directory]::CreateDirectory($d) }
    [IO.File]::WriteAllText((Join-Path $gf 'FarGame.exe'),'stand-in')
    [IO.File]::WriteAllText((Join-Path $gf 'Engine\Binaries\Win64\CrashReportClient.exe'),('x'*5000))
    [IO.File]::WriteAllText((Join-Path $gf 'Far\Binaries\Win64\Far-Win64-Shipping.exe'),('x'*3000))
    [IO.File]::WriteAllText((Join-Path $apps 'appmanifest_4242.acf'),"`"AppState`"`n{`n`t`"appid`"`t`t`"4242`"`n`t`"name`"`t`t`"Far Game`"`n`t`"installdir`"`t`t`"Far Game`"`n}")
    $script:Yum['TestSteamLibraries']=@($lib)
    Assert-That ((Find-YumGameMainExe -Folder $gf) -eq 'Far-Win64-Shipping.exe') 'The program that really runs is found (not the crash reporter or the small starter).'
    $sg=Get-YumSteamGameForTarget -Target (Join-Path $gf 'FarGame.exe') -Shell $sh
    Assert-That ($null -ne $sg -and $sg.AppId -eq '4242' -and $sg.Name -eq 'Far Game') 'A program in steamapps\common is known as its Steam game.'
    [IO.File]::WriteAllText((Join-Path $d1 'Far Game.url'),"[InternetShortcut]`r`nURL=steam://rungameid/4242`r`n")
    [IO.File]::WriteAllText((Join-Path $d1 'Other Game.url'),"[InternetShortcut]`r`nURL=steam://rungameid/42420`r`n")
    $sg2=Get-YumSteamGameForTarget -Target (Join-Path $d1 'Far Game.url') -Shell $sh
    Assert-That ($sg2.AppId -eq '4242' -and $sg2.Folder -eq $gf) 'A Steam desktop shortcut leads to the game''s folder.'
    $fg=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Far Game';Target=(Join-Path $gf 'FarGame.exe');GameExe='Far-Win64-Shipping.exe'})
    $r=New-YumGameShortcut -Game $fg
    Assert-That ($r.Replaced -and $r.Path -eq (Join-Path $d1 'Far Game.lnk') -and -not [IO.File]::Exists((Join-Path $d1 'Far Game.url'))) 'Added by its program: the Steam desktop shortcut is the one swapped (no second icon).'
    Assert-That ([IO.File]::Exists((Join-Path $d1 'Other Game.url'))) 'Another Steam game''s shortcut (4242 vs 42420) is left alone.'
    Assert-That ((Restore-YumGameDesktopShortcut -Name 'Far Game' -Game $fg) -eq 1 -and [IO.File]::Exists((Join-Path $d1 'Far Game.url'))) 'Removing it puts the Steam shortcut back.'
    $script:Yum['TestSteamLibraries']=@($lib,'Q:\NotPluggedIn\SteamLibrary')
    Assert-That ($null -eq (Get-YumSteamGameForTarget -Target 'Q:\NotPluggedIn\SteamLibrary\steamapps\common\X\x.exe' -Shell $sh)) 'A library on a missing drive is no error.'
    $nl=Get-YumSteamGameForTarget -Target 'steam://rungameid/999' -Shell $sh
    Assert-That ($nl.AppId -eq '999' -and -not $nl.Folder) 'A Steam game that is not installed here is still known by its number.'
    # What the window shows when a Steam game is added: the game's own name, its real program, and a plain sentence
    # (no Steam file names or numbers). Not installed: says so plainly instead of guessing.
    $det=Get-YumGameLaunchSteamDetails -Target (Join-Path $d1 'Far Game.url')
    Assert-That ($det.Name -eq 'Far Game' -and $det.Exe -eq 'Far-Win64-Shipping.exe') ('Adding the Steam shortcut fills in the name and the program: {0} / {1}' -f $det.Name,$det.Exe)
    Assert-That ($det.Note -eq 'Found Far Game in your Steam library - it runs as Far-Win64-Shipping.exe.' -and $det.Note -notmatch '(?i)appid|acf|steamapps|rungameid|manifest|null') ('The note is plain words: {0}' -f $det.Note)
    $miss=Get-YumGameLaunchSteamDetails -Target 'steam://rungameid/999'
    Assert-That (-not $miss.Exe -and $miss.Note -match 'not installed here' -and $miss.Note -match 'plugged in') ('Not installed: said plainly: {0}' -f $miss.Note)
    $none=Get-YumGameLaunchSteamDetails -Target (Join-Path $gf 'nothing.txt')
    Assert-That (-not $none.Name -and -not $none.Exe -and -not $none.Note) 'Not a Steam game: nothing is added to the window.'
    $plain=ConvertTo-YumGameLaunch ([pscustomobject]@{Name=$det.Name;Target=(Join-Path $d1 'Far Game.url');GameExe=$det.Exe})
    Assert-That ($plain.GameExe -eq 'Far-Win64-Shipping.exe') 'The program found is accepted as the game program.'
    # A Unity game: the one program next to UnityCrashHandler64.exe (which is bigger but never the game).
    $uf=Join-Path $apps 'common\Unity Game'; [void][IO.Directory]::CreateDirectory($uf)
    [IO.File]::WriteAllText((Join-Path $uf 'Unity Game.exe'),'x'); [IO.File]::WriteAllText((Join-Path $uf 'UnityCrashHandler64.exe'),('x'*4000))
    Assert-That ((Find-YumGameMainExe -Folder $uf) -eq 'Unity Game.exe') 'A Unity game''s program is found, not its crash handler.'
    # The Spell Brigade (QA 2026-12-12): a bigger Epic online-services starter sits next to the Unity program.
    $sb=Join-Path $apps 'common\Spell Game'; [void][IO.Directory]::CreateDirectory((Join-Path $sb 'SpellGame_Data'))
    [IO.File]::WriteAllText((Join-Path $sb 'SpellGame.exe'),'x'); [IO.File]::WriteAllText((Join-Path $sb 'EOSBootstrapper.exe'),('x'*6000)); [IO.File]::WriteAllText((Join-Path $sb 'Launcher2.exe'),('x'*5000))
    Assert-That ((Find-YumGameMainExe -Folder $sb) -eq 'SpellGame.exe') ('A Unity program (with its _Data folder) wins over bigger helpers: {0}' -f (Find-YumGameMainExe -Folder $sb))
    Assert-That ((Find-YumGameMainExe -Folder (Join-Path $apps 'common\Not There')) -eq '') 'No folder: no program, no error.'
    # Quick enough to do while the window is open: 300 games in the library, looked up by program and by link.
    for($i=1;$i -le 300;$i++){ [IO.File]::WriteAllText((Join-Path $apps ('appmanifest_{0}.acf' -f (90000+$i))),("`"AppState`"`n{{`n`t`"name`"`t`t`"G{0}`"`n`t`"installdir`"`t`t`"G{0}`"`n}}" -f $i)) }
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $q1=Get-YumSteamGameForTarget -Target (Join-Path $gf 'FarGame.exe') -Shell $sh; $q2=Get-YumGameLaunchSteamDetails -Target (Join-Path $d1 'Far Game.url'); $sw.Stop()
    Assert-That ($q1.AppId -eq '4242' -and $q2.Exe -eq 'Far-Win64-Shipping.exe' -and $sw.ElapsedMilliseconds -lt 3000) ('Lookup with 300 games in the library takes {0} ms (must be under 3 s).' -f $sw.ElapsedMilliseconds)
} finally {
    try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{}
    $script:Yum.Remove('TestGameDesktops'); $script:Yum.Remove('TestSteamLibraries')
    try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }catch{}
}
# 5. The window: a rename is remembered and applied on save; Remove uses the saved name and the game.
$dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\GameLaunchDialog.ps1'))
Assert-That ($dl -match 'RenameFrom=@\{\}' -and $dl -match '\$State\.RenameFrom\[\[string\]\$g\.Name\]=\$orig' -and $dl -match 'Rename-YumGamePlayShortcut -OldName \(\[string\]\$State\.RenameFrom\[\$k\]\) -NewName \(\[string\]\$k\)') 'Renames are moved to the shortcut when saved.'
Assert-That ($dl -match 'Restore-YumGameDesktopShortcut -Name \$was -Game \$gameGone') 'Remove puts back by the saved name and by the game.'
'GameShortcutMatchTest passed.'
