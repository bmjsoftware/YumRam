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
} finally {
    try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{}
    $script:Yum.Remove('TestGameDesktops')
    try{ Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }catch{}
}
# 5. The window: a rename is remembered and applied on save; Remove uses the saved name and the game.
$dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\GameLaunchDialog.ps1'))
Assert-That ($dl -match 'RenameFrom=@\{\}' -and $dl -match '\$State\.RenameFrom\[\[string\]\$g\.Name\]=\$orig' -and $dl -match 'Rename-YumGamePlayShortcut -OldName \(\[string\]\$State\.RenameFrom\[\$k\]\) -NewName \(\[string\]\$k\)') 'Renames are moved to the shortcut when saved.'
Assert-That ($dl -match 'Restore-YumGameDesktopShortcut -Name \$was -Game \$gameGone') 'Remove puts back by the saved name and by the game.'
'GameShortcutMatchTest passed.'
