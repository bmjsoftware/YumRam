#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (user report):
#  - "Put a shortcut on my desktop" swaps the game's own desktop shortcut (same name, same picture) instead of
#    adding a second "(prepared by YUMRAM)" icon; the original is kept and put back when the game is removed or
#    YUMRAM is uninstalled. Only temporary folders are used here - never your desktop.
#  - Play with YUMRAM: Save gave no sign; it now saves and closes.
#  - Settings > Appearance: the theme cards caught the mouse wheel; a theme is saved by Apply, which asks
#    "Restart now / Later".
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }

$tmp=Join-Path $env:TEMP ('yum-gameshortcut-'+[guid]::NewGuid().ToString('N').Substring(0,8))
# Windows stores shortcut targets in long form; GitHub's temp folder comes as a short 8.3 name (C:\Users\RUNNER~1\...),
# so the test folder is turned into its long form first, the way a shortcut reads it back.
[void][IO.Directory]::CreateDirectory($tmp)
$probeSh=New-Object -ComObject WScript.Shell; $probe=Join-Path $tmp 'probe.lnk'; $ps0=$probeSh.CreateShortcut($probe); $ps0.TargetPath=$tmp; $ps0.Save()
$tmp=[string]$probeSh.CreateShortcut($probe).TargetPath; [IO.File]::Delete((Join-Path $tmp 'probe.lnk'))
$d1=Join-Path $tmp 'Desktop'; $d2=Join-Path $tmp 'Public'; $kept=Join-Path $tmp 'kept'
foreach($d in $d1,$d2){ [void][IO.Directory]::CreateDirectory($d) }
$script:Yum['TestGameDesktops']=@([pscustomobject]@{Path=$d1;Backup=(Join-Path $kept 'Desktop')},[pscustomobject]@{Path=$d2;Backup=(Join-Path $kept 'Public desktop')})
$sh=New-Object -ComObject WScript.Shell
try{
    $gameDir=Join-Path $tmp 'Games'; [void][IO.Directory]::CreateDirectory($gameDir)
    $gameExe=Join-Path $gameDir 'mygame.exe'; [IO.File]::WriteAllText($gameExe,'stand-in, never run')
    $iconFile=Join-Path $gameDir 'mygame.ico'; [IO.File]::WriteAllBytes($iconFile,[byte[]](0,0,1,0))

    # 1. A program game with its own desktop shortcut: swapped in place, same name and picture.
    $own=Join-Path $d1 'My Game.lnk'; $s=$sh.CreateShortcut($own); $s.TargetPath=$gameExe; $s.IconLocation=('{0},0' -f $iconFile); $s.Save()
    $g1=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Test Game';Target=$gameExe})
    $r=New-YumGameShortcut -Game $g1
    Assert-That ($r.Replaced -and $r.Path -eq $own) 'The game''s own desktop shortcut is the one replaced (same name, same place).'
    $i=Get-YumShortcutInfo -Path $own -Shell $sh
    Assert-That (Test-YumPlayShortcut -Info $i -Name 'Test Game') 'It now starts the game through YUMRAM (--play "Test Game").'
    Assert-That ($i.Icon -eq ('{0},0' -f $iconFile)) ('It keeps the same picture ({0}).' -f $i.Icon)
    Assert-That (@(Get-ChildItem -LiteralPath $d1).Count -eq 1) 'No second icon on the desktop.'
    Assert-That ([IO.File]::Exists((Join-Path $kept 'Desktop\My Game.lnk')) -and -not $r.NewTarget) 'The original is kept; the game still starts from its program.'
    $r2=New-YumGameShortcut -Game $g1
    Assert-That ($r2.Path -eq $own -and -not $r2.Replaced -and @(Get-ChildItem -LiteralPath $d1).Count -eq 1) 'Pressing it again keeps the same shortcut (no second icon).'
    Assert-That ((Get-YumShortcutInfo -Path (Join-Path $kept 'Desktop\My Game.lnk') -Shell $sh).Target -eq $gameExe) 'The kept original is still the game''s own shortcut, not YUMRAM''s.'

    # 2. A launcher game added from its desktop .url (like Steam's): swapped for a .lnk with the same name and
    #    picture; the game now starts through the kept original.
    $url=Join-Path $d2 'Cool Game.url'; [IO.File]::WriteAllText($url,("[InternetShortcut]`r`nURL=steam://rungameid/1`r`nIconFile={0}`r`nIconIndex=0`r`n" -f $iconFile))
    $g2=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Cool Game';Target=$url})
    $r=New-YumGameShortcut -Game $g2
    Assert-That ($r.Replaced -and $r.Path -eq (Join-Path $d2 'Cool Game.lnk') -and -not [IO.File]::Exists($url)) 'A .url game shortcut is replaced by one with the same name.'
    Assert-That ((Get-YumShortcutInfo -Path $r.Path -Shell $sh).Icon -eq ('{0},0' -f $iconFile)) 'It keeps the .url''s picture.'
    Assert-That ($r.NewTarget -eq (Join-Path $kept 'Public desktop\Cool Game.url') -and [IO.File]::Exists($r.NewTarget)) 'The game now starts through the kept original (never through its own YUMRAM shortcut).'

    # 3. No shortcut on the desktop: a new one named after the game.
    $g3=ConvertTo-YumGameLaunch ([pscustomobject]@{Name='Third';Target=(Join-Path $gameDir 'other.exe')})
    [IO.File]::WriteAllText($g3.Target,'stand-in')
    $r=New-YumGameShortcut -Game $g3
    Assert-That (-not $r.Replaced -and $r.Path -eq (Join-Path $d1 'Third.lnk')) 'Without one, a new shortcut is named after the game.'

    # 4. Removing a game puts its original back and takes YUMRAM's away.
    Assert-That ((Restore-YumGameDesktopShortcut -Name 'Test Game') -eq 1) 'Test Game: one original put back.'
    Assert-That ((Get-YumShortcutInfo -Path $own -Shell $sh).Target -eq $gameExe -and -not [IO.File]::Exists((Join-Path $kept 'Desktop\My Game.lnk'))) 'My Game.lnk starts the game itself again.'
    Assert-That ((Restore-YumGameDesktopShortcut -Name 'Cool Game') -eq 1 -and [IO.File]::Exists($url) -and -not [IO.File]::Exists((Join-Path $d2 'Cool Game.lnk'))) 'Cool Game.url is back, YUMRAM''s .lnk is gone.'
    Assert-That ((Restore-YumGameDesktopShortcut -Name 'Third') -eq 0 -and -not [IO.File]::Exists((Join-Path $d1 'Third.lnk'))) 'A shortcut YUMRAM made itself is just removed.'
} finally {
    try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{}
    $script:Yum.Remove('TestGameDesktops')
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# 5. Uninstall puts the originals back too (same folder names as the PowerShell side).
$ln=[IO.File]::ReadAllText((Join-Path $repoRoot 'Launcher\YumramLauncher.cs'))
$gl=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\GameLaunch.ps1'))
Assert-That ($ln -match 'RestoreGameShortcuts\(rootFull\);' -and $ln -match '"Game shortcuts"' -and $ln -match '"Public desktop"') 'The uninstaller puts kept game shortcuts back.'
Assert-That ($gl -match "'Game shortcuts'" -and $gl -match "'Public desktop'") 'Same folder names in YUMRAM and the uninstaller.'

# 6. Play with YUMRAM: Save says it saved and closes.
$gd=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\GameLaunchDialog.ps1'))
Assert-That ($gd -match 'Save\.Add_Click[^\r\n]*if\(Save-YumGameLaunchAll -State \$st\)[^\r\n]*\$st\.Window\.Close\(\)') 'Save closes the window once it has saved.'
Assert-That ($gd -notmatch '\$(st|State)\.Ui\.Problem\.Text=(?!\$Text)') 'Every note goes through Set-YumGameLaunchNote (right colour).'

# 7. Settings > Appearance.
$sx=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
Assert-That ($sx -match '<ListBox x:Name="ThemeList"[\s\S]{0,400}<ListBox\.Template><ControlTemplate TargetType="ListBox"><ItemsPresenter/>') 'The theme cards have no scroll area of their own (the page scrolls with the wheel over them).'
Assert-That ($sx -notmatch 'ThemeRestart') 'No separate Restart now button.'
Add-Type -AssemblyName PresentationFramework
$lb=New-Object System.Windows.Controls.ListBox; [void]$lb.Items.Add([pscustomobject]@{Name='Dark'}); [void]$lb.Items.Add([pscustomobject]@{Name='Light'}); $lb.SelectedIndex=0
$a=Get-YumSettingsSnapshot -Ui @{ThemeList=$lb}; $lb.SelectedIndex=1; $b=Get-YumSettingsSnapshot -Ui @{ThemeList=$lb}
Assert-That ($a -ne $b) 'A new theme pick counts as an unsaved change.'
$dl=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
$ia=$dl.IndexOf("Update-YumConfigValue -Name Theme -Value"); $ib=$dl.IndexOf('Request-YumThemeRestart -Label'); $ic=$dl.IndexOf('Apply-YumUiConfig;try{Show-YumToast')
Assert-That ($ia -gt 0 -and $ic -gt $ia -and $ib -gt $ic) 'Apply saves the theme with the other settings, then asks about the restart.'
$script:asked=$null; $script:restarted=0
function Show-YumConfirmOption { param([string]$Title,[string]$Heading,[string]$Message,[string]$Option,[string]$OkText,[string]$CancelText) $script:asked=@{Heading=$Heading;Ok=$OkText;Cancel=$CancelText;Option=$Option}; return [pscustomobject]@{Ok=$false;Checked=$false} }
function Restart-YumApp { $script:restarted++ }
# GitHub #52: after "Later", only an Apply that changes the theme asks again.
Assert-That ($dl -match '\$themeNew=\(\[string\]\$script:Yum\.Config\[''Theme''\] -ne \[string\]\$u\.ThemeList\.SelectedItem\.Name\)' -and $dl -match 'if\(\$themeNew -and \$null -ne \$tp') 'The restart question comes only when this Apply changed the theme.'
Assert-That (-not (Request-YumThemeRestart -Label 'Light') -and $script:restarted -eq 0) 'Later: no restart.'
Assert-That ($script:asked.Ok -eq 'Restart now' -and $script:asked.Cancel -eq 'Later' -and -not $script:asked.Option -and $script:asked.Heading -match 'Light') 'The question names the theme and offers Restart now / Later (no tick box).'
function Show-YumConfirmOption { param([string]$Title,[string]$Heading,[string]$Message,[string]$Option,[string]$OkText,[string]$CancelText) return [pscustomobject]@{Ok=$true;Checked=$false} }
Assert-That ((Request-YumThemeRestart -Label 'Light') -and $script:restarted -eq 1) 'Restart now restarts.'
'GameShortcutAndThemeTest passed.'
