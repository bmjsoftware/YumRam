#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.7 (user report):
#  - "Put a shortcut on my desktop" swaps the game's own desktop shortcut (same name, same picture) instead of
#    adding a second "(prepared by YUMRAM)" icon; the original is kept and put back when the game is removed or
#    YUMRAM is uninstalled. Only temporary folders are used here - never your desktop.
#  - Play with YUMRAM: Save gave no sign; it now saves and closes.
#  - Settings > Appearance: the theme cards caught the mouse wheel; a theme is saved by Apply, which asks
#    "Restart now / Later". 5.28.9 (T1): that question never came (5.28.7-5.28.8) - now tested on the real page.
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
Assert-That ($sx -notmatch 'ThemeRestart(?!Now)') 'No other Restart button than the saved-theme note''s Restart now.'
Add-Type -AssemblyName PresentationFramework
$lb=New-Object System.Windows.Controls.ListBox; [void]$lb.Items.Add([pscustomobject]@{Name='Dark'}); [void]$lb.Items.Add([pscustomobject]@{Name='Light'}); $lb.SelectedIndex=0
$a=Get-YumSettingsSnapshot -Ui @{ThemeList=$lb}; $lb.SelectedIndex=1; $b=Get-YumSettingsSnapshot -Ui @{ThemeList=$lb}
Assert-That ($a -ne $b) 'A new theme pick counts as an unsaved change.'
$script:asked=$null; $script:restarted=0
function Show-YumConfirmOption { param([string]$Title,[string]$Heading,[string]$Message,[string]$Option,[string]$OkText,[string]$CancelText) $script:asked=@{Heading=$Heading;Message=$Message;Ok=$OkText;Cancel=$CancelText;Option=$Option}; return [pscustomobject]@{Ok=$false;Checked=$false} }
function Restart-YumApp { $script:restarted++ }
Assert-That (-not (Request-YumThemeRestart -Label 'Light') -and $script:restarted -eq 0) 'Later: no restart.'
Assert-That ($script:asked.Ok -eq 'Restart now' -and $script:asked.Cancel -eq 'Later' -and -not $script:asked.Option -and $script:asked.Heading -eq 'Theme saved. Restart YUMRAM now to use it?' -and $script:asked.Message -match '^Light is saved') 'The question: "Theme saved. Restart YUMRAM now to use it?" - Restart now / Later (no tick box).'
function Show-YumConfirmOption { param([string]$Title,[string]$Heading,[string]$Message,[string]$Option,[string]$OkText,[string]$CancelText) return [pscustomobject]@{Ok=$true;Checked=$false} }
Assert-That ((Request-YumThemeRestart -Label 'Light') -and $script:restarted -eq 1) 'Restart now restarts.'
# 8. 5.28.9 (T1): the real Settings page, built offscreen with a test config folder - pick a new theme, press Apply.
#    The restart question never came in 5.28.7-5.28.8 (the Apply work runs in Use-YumConfigBatch's own scope).
$cfgDir=Join-Path $env:TEMP ('yum-themecfg-'+[guid]::NewGuid().ToString('N').Substring(0,8)); [void][IO.Directory]::CreateDirectory($cfgDir)
$keepCfg=@{Dir=$script:Yum.ConfigDirectory;File=$script:Yum.ConfigFile;State=$script:Yum.StateFile}
$script:Yum.ConfigDirectory=$cfgDir; $script:Yum.ConfigFile=Join-Path $cfgDir 'config.json'; $script:Yum.StateFile=Join-Path $cfgDir 'state.json'   # never the real config
$script:logged=New-Object System.Collections.ArrayList; $script:asks=New-Object System.Collections.ArrayList; $script:win=$null
function Enter-YumPage { param($Key,$Window,[switch]$Persistent) $script:win=$Window; return $true }
function Show-YumConfirmOption { param($Title,$Heading,$Message,$Option,$OptionNote,$Checked,$OkText,$CancelText,[switch]$Warning) [void]$script:asks.Add([string]$Heading); return [pscustomobject]@{Ok=$false;Checked=$false} }
function Show-YumMessage { param($Message,$Title,$Buttons,$Icon) [void]$script:logged.Add('MESSAGE: '+$Message); return 'OK' }
function Write-YumLogException { param($Context,$Exception) [void]$script:logged.Add(('{0}: {1}' -f $Context,$Exception.Message)) }
function Apply-YumUiConfig {}
function Register-YumGlobalHotkey {}
function Show-YumToast { param($Text,$Kind,$Seconds) }
function Set-YumElevationChoice { param($Mode,$StartWithWindows) [pscustomobject]@{Success=$true;Message=''} }
function Get-YumElevatedTask { 'stub' }
function Initialize-YumTray {}
function Remove-YumTray {}
function Start-YumMonitoring {}
function Stop-YumMonitoring {}
function Open-TestSettings {
    $script:win=$null; $null=Show-YumSettings; if($null -eq $script:win){ throw 'Settings window was not built.' }
    $c=$script:win.Content; $script:win.Content=$null
    foreach($rk in @($script:win.Resources.Keys)){ if(-not $c.Resources.Contains($rk)){ $c.Resources[$rk]=$script:win.Resources[$rk] } }
    $b=New-Object System.Windows.Controls.Border; $b.Child=$c
    $tc=$script:win.FindName('ThemeList'); $p=$tc; while($null -ne $p -and -not ($p -is [System.Windows.Controls.TabItem])){ $p=[System.Windows.LogicalTreeHelper]::GetParent($p) }
    if($null -ne $p){ $p.IsSelected=$true }
    return @{Win=$script:win;Root=$b}
}
function Set-TestLayout($Root,[double]$Width){ $Root.Measure((New-Object System.Windows.Size $Width,900)); $Root.Arrange((New-Object System.Windows.Rect 0,0,$Width,900)); $Root.UpdateLayout() }
$click=New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)
try{
    $script:Yum.Config['Theme']='Dark'; [void](Initialize-YumThemeMap -Name 'Dark')
    $s=Open-TestSettings; Set-TestLayout $s.Root 1100
    $tl=$s.Win.FindName('ThemeList'); $note=$s.Win.FindName('ThemeNote'); $ap=$s.Win.FindName('Apply'); $val=$s.Win.FindName('Validation'); $bar=$s.Win.FindName('ThemeSavedBar'); $barText=$s.Win.FindName('ThemeSavedText'); $rn=$s.Win.FindName('ThemeRestartNow')
    Assert-That ([string]$tl.SelectedItem.Name -eq 'Dark' -and $note.Text -eq 'In use: Dark.' -and [string]$bar.Visibility -eq 'Collapsed') ('Opened: Dark is picked and in use, no saved-theme note ({0}).' -f $note.Text)
    Assert-That ([string]$tl.SelectedItem.Badge -match 'In use$') 'The running theme''s card says In use.'

    # Layout: two columns - Follow Windows alone, Dark | Light, then each dark | light pair; the same at 100/125/150 %.
    $items=@($tl.ItemsSource); $at=@{}; foreach($it in $items){ $at[[string]$it.Name]=$it }
    Assert-That ([string]$items[0].Name -eq 'System' -and $at.System.Span -eq 2 -and $at.System.Row -eq 0) 'Follow Windows is the first row, full width.'
    Assert-That ($at.Dark.Row -eq 1 -and $at.Dark.Column -eq 0 -and $at.Light.Row -eq 1 -and $at.Light.Column -eq 1) 'Then Dark | Light.'
    foreach($n in @('Bubblegum','Lavender','Midnight','Ocean','Forest','Sunset','Crimson')){ Assert-That ($at[$n].Row -eq $at[$n+'Light'].Row -and $at[$n].Column -eq 0 -and $at[$n+'Light'].Column -eq 1) ("$n | ${n}Light on one row.") }
    $rows=@($items | Group-Object Row); Assert-That (@($rows | Where-Object { $_.Count -gt 2 }).Count -eq 0 -and @($items | Where-Object { $_.Span -eq 1 -and $_.Column -gt 1 }).Count -eq 0) 'Never more than two cards on a row.'
    Assert-That ((@($items | ForEach-Object { '{0}/{1}' -f $_.Row,$_.Column } | Sort-Object -Unique)).Count -eq $items.Count) 'No two cards in the same place.'
    foreach($scale in 1.0,1.25,1.5){
        Set-TestLayout $s.Root ([math]::Round(1100/$scale))
        $cd=$tl.ItemContainerGenerator.ContainerFromItem($at.Dark); $cl=$tl.ItemContainerGenerator.ContainerFromItem($at.Light); $cs=$tl.ItemContainerGenerator.ContainerFromItem($at.System)
        Assert-That ($null -ne $cd -and $null -ne $cl -and $null -ne $cs) 'Every card is built.'
        $pd=$cd.TranslatePoint((New-Object System.Windows.Point 0,0),$tl); $pl=$cl.TranslatePoint((New-Object System.Windows.Point 0,0),$tl)
        Assert-That ([math]::Abs($cd.ActualWidth-$cl.ActualWidth) -lt 1 -and $cd.ActualWidth -gt 150 -and [math]::Abs($pd.Y-$pl.Y) -lt 1 -and $pl.X -gt $pd.X) ('{0:P0}: Dark and Light side by side, same width ({1:N1}/{2:N1} at {3:N1},{4:N1} / {5:N1},{6:N1}).' -f $scale,$cd.ActualWidth,$cl.ActualWidth,$pd.X,$pd.Y,$pl.X,$pl.Y)
        Assert-That ($cs.ActualWidth -gt ($cd.ActualWidth*1.9)) ('{0:P0}: Follow Windows fills the row.' -f $scale)
        Assert-That ([System.Windows.Automation.AutomationProperties]::GetName($cd) -eq 'Dark') 'A screen reader reads the theme''s name.'
        # T1 addendum (CEO): at every scale the picked card's badge sits next to its name - never over the preview or the name.
        $cp=[System.Windows.Media.VisualTreeHelper]::GetChild($cd,0); $card=$tl.ItemTemplate.FindName('Card',$cp)
        $bd=$tl.ItemTemplate.FindName('Badge',$cp); $pv=$tl.ItemTemplate.FindName('Preview',$cp); $lbl=$tl.ItemTemplate.FindName('CardLabel',$cp)
        $rect={ param($el) $el.TransformToAncestor($card).TransformBounds((New-Object System.Windows.Rect 0,0,$el.ActualWidth,$el.ActualHeight)) }
        $rb=& $rect $bd; $rp=& $rect $pv; $rl=& $rect $lbl
        Assert-That ([string]$bd.Visibility -eq 'Visible' -and $rb.Width -gt 20 -and -not $rb.IntersectsWith($rp) -and -not $rb.IntersectsWith($rl) -and $rb.Right -le ($card.ActualWidth+0.5) -and $rb.Top -ge $rp.Bottom) ('{0:P0}: the badge is next to the name, clear of the preview (badge {1}, preview {2}, name {3}).' -f $scale,$rb,$rp,$rl)
    }
    Set-TestLayout $s.Root 1100

    # T1 addendum (CEO): the arrow keys follow the two columns (9 moves), and the picked card is brought into view.
    $byPos=@{}; foreach($it in $items){ $byPos[('{0}/{1}' -f $it.Row,$it.Column)]=[string]$it.Name }
    $tl.SelectedItem=$at.System
    $moves=@(@('Down','1/0'),@('Right','1/1'),@('Down','2/1'),@('Down','3/1'),@('Left','3/0'),@('Up','2/0'),@('Up','1/0'),@('Up','0/0'),@('Up','0/0'))
    $k=0
    foreach($m in $moves){
        $k++; Assert-That (Move-YumThemeCardSelection -List $tl -Key $m[0]) ('Move {0} ({1}) is used.' -f $k,$m[0])
        Assert-That ([string]$tl.SelectedItem.Name -eq $byPos[$m[1]]) ('Move {0}: {1} goes to {2} (got {3}).' -f $k,$m[0],$byPos[$m[1]],$tl.SelectedItem.Name)
    }
    Assert-That ($k -eq 9) 'Nine arrow moves.'
    Assert-That ((Get-YumThemeCardMove -Cards $items -From 'Dark' -Key 'Right') -eq 'Light' -and (Get-YumThemeCardMove -Cards $items -From 'Light' -Key 'Left') -eq 'Dark' -and (Get-YumThemeCardMove -Cards $items -From 'Light' -Key 'Right') -eq $byPos['2/0'] -and (Get-YumThemeCardMove -Cards $items -From 'System' -Key 'Left') -eq 'System') 'Left / Right go card by card, row by row, and stop at the ends.'
    Assert-That ((Get-YumThemeCardMove -Cards $items -From 'Light' -Key 'Up') -eq 'System' -and (Get-YumThemeCardMove -Cards $items -From ([string]$items[-1].Name) -Key 'Down') -eq [string]$items[-1].Name) 'Up from Light reaches Follow Windows; Down on the last row stays.'
    $sv=$tl; while($null -ne $sv -and -not ($sv -is [System.Windows.Controls.ScrollViewer])){ $sv=[System.Windows.Media.VisualTreeHelper]::GetParent($sv) }
    Assert-That ($null -ne $sv) 'The Appearance page scrolls.'
    Set-TestLayout $s.Root 1100; $sv.ScrollToTop(); $s.Root.UpdateLayout()
    [void](Move-YumThemeCardSelection -List $tl -Key 'End'); $s.Root.UpdateLayout()
    $ce=$tl.ItemContainerGenerator.ContainerFromItem($tl.SelectedItem); $pe=$ce.TranslatePoint((New-Object System.Windows.Point 0,0),$sv)
    Assert-That ([string]$tl.SelectedItem.Name -eq [string]$items[-1].Name -and $pe.Y -ge -1 -and ($pe.Y+$ce.ActualHeight) -le ($sv.ViewportHeight+1)) ('End picks the last card and scrolls it into view (top {0:N0}, height {1:N0}, view {2:N0}, offset {3:N0}).' -f $pe.Y,$ce.ActualHeight,$sv.ViewportHeight,$sv.VerticalOffset)
    [void](Move-YumThemeCardSelection -List $tl -Key 'Home'); $s.Root.UpdateLayout()
    $ch=$tl.ItemContainerGenerator.ContainerFromItem($tl.SelectedItem); $ph=$ch.TranslatePoint((New-Object System.Windows.Point 0,0),$sv)
    Assert-That ([string]$tl.SelectedItem.Name -eq 'System' -and $ph.Y -ge -1 -and ($ph.Y+$ch.ActualHeight) -le ($sv.ViewportHeight+1)) ('Home picks Follow Windows and scrolls back to it (top {0:N0}).' -f $ph.Y)
    $dlg=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Dialogs.ps1'))
    Assert-That ($dlg -match '\$tl\.Add_PreviewKeyDown\(' -and $dlg -match 'Move-YumThemeCardSelection -List \$s -Key \$k' -and $dlg -match '\$tl\.Add_Loaded\(\{param\(\$s,\$e\) try\{ \[void\]\(Show-YumThemeCardInView -List \$s\)') 'The page wires the arrow keys and brings the picked card into view on open.'
    $tl.SelectedItem=$at.Dark; Assert-That ($script:logged.Count -eq 0) ('Nothing logged by the moves: {0}' -f ($script:logged -join ' | '))
    Set-TestLayout $s.Root 1100

    # T1.5: a wrong value elsewhere plus a new theme - nothing saved, the footer names the box, no question.
    $s.Win.FindName('MinimumAvailable').Text='abc'; $tl.SelectedItem=$at.Ocean
    Assert-That ($note.Text -eq 'Ocean - press Apply to use it.') ('A new pick says to press Apply ({0}).' -f $note.Text)
    Assert-That ([string]$tl.SelectedItem.Badge -match 'Selected$') 'The picked card says Selected (it is not in use yet).'
    $script:logged.Clear(); $ap.RaiseEvent($click)
    Assert-That ($script:asks.Count -eq 0 -and [string]$script:Yum.Config['Theme'] -eq 'Dark' -and $val.Text -match [regex]::Escape((Get-YumSettingLabel -Key 'MinimumAvailableGB'))) ('Wrong value: nothing saved, no restart question, the footer names the box ({0}).' -f $val.Text)
    $s.Win.FindName('MinimumAvailable').Text='4.0'

    # The real Apply: asked exactly once, nothing logged, the theme saved in the file, the page says so.
    $script:logged.Clear(); $ap.RaiseEvent($click)
    Assert-That ($script:logged.Count -eq 0) ('Apply logs nothing: {0}' -f ($script:logged -join ' | '))
    Assert-That ($script:asks.Count -eq 1 -and $script:asks[0] -eq 'Theme saved. Restart YUMRAM now to use it?') ('Apply with a new theme asks once ({0}).' -f $script:asks.Count)
    $cf=Get-Item -LiteralPath (Join-Path $cfgDir 'config.json') -ErrorAction SilentlyContinue
    Assert-That ($null -ne $cf -and [string](Get-Content -LiteralPath $cf.FullName -Raw | ConvertFrom-Json).Theme -eq 'Ocean') 'Ocean is saved in the (test) config file.'
    Assert-That ($val.Text -eq 'Settings saved. The new theme shows after a restart.') ('Footer: {0}' -f $val.Text)
    Assert-That ($note.Text -eq 'Saved: Ocean (shows after a restart). Showing now: Dark.') ('Note: {0}' -f $note.Text)
    Assert-That ([string]$bar.Visibility -eq 'Visible' -and $barText.Text -eq 'Ocean is saved - it shows after YUMRAM restarts.') ('Top of the box: {0}' -f $barText.Text)
    # GitHub #52: Later, then Apply again without a new theme - no second question.
    $ap.RaiseEvent($click)
    Assert-That ($script:asks.Count -eq 1 -and $script:logged.Count -eq 0) 'A second Apply without a new theme does not ask again.'
    # Restart now (top of the box) restarts - but not over unsaved changes.
    $script:restarted=0; $tl.SelectedItem=$at.Forest; $rn.RaiseEvent($click)
    Assert-That ($script:restarted -eq 0 -and $val.Text -match 'Press Apply first') 'Restart now with an unsaved pick asks to Apply first.'
    $tl.SelectedItem=$at.Ocean; $rn.RaiseEvent($click)
    Assert-That ($script:restarted -eq 1) 'Restart now restarts YUMRAM.'
    # Picking the running theme again: back to no restart needed after Apply.
    $tl.SelectedItem=$at.Dark; Assert-That ($note.Text -eq 'In use: Dark. Press Apply to keep it.') ('Back to the running theme: {0}' -f $note.Text)
    $ap.RaiseEvent($click)
    Assert-That ($script:asks.Count -eq 1 -and [string]$bar.Visibility -eq 'Collapsed' -and $note.Text -eq 'In use: Dark.' -and $val.Text -eq 'Settings saved and applied.') 'Applying the running theme again needs no restart and asks nothing.'

    # Opened again before a restart: the saved theme is picked, In use stays the running one.
    $script:Yum.Config['Theme']='Ocean'
    $s2=Open-TestSettings; Set-TestLayout $s2.Root 1100; $tl2=$s2.Win.FindName('ThemeList')
    Assert-That ([string]$tl2.SelectedItem.Name -eq 'Ocean' -and $s2.Win.FindName('ThemeNote').Text -eq 'Saved: Ocean (shows after a restart). Showing now: Dark.' -and [string]$s2.Win.FindName('ThemeSavedBar').Visibility -eq 'Visible') 'Reopened before a restart: Ocean picked, Dark still shown as in use.'
    Assert-That ([string]$tl2.SelectedItem.Badge -match 'Selected$' -and [string]@($tl2.ItemsSource | Where-Object { $_.Name -eq 'Dark' })[0].Badge -match 'In use$') 'Badges: Ocean Selected, Dark In use.'
    Assert-That ($script:logged.Count -eq 0) ('Nothing logged: {0}' -f ($script:logged -join ' | '))
} finally {
    $script:Yum.ConfigDirectory=$keepCfg.Dir; $script:Yum.ConfigFile=$keepCfg.File; $script:Yum.StateFile=$keepCfg.State
    Remove-Item -LiteralPath $cfgDir -Recurse -Force -ErrorAction SilentlyContinue
}

# 9. The notes, without a window.
$cards=@([pscustomobject]@{Name='Dark';Label='Dark'},[pscustomobject]@{Name='Light';Label='Light'},[pscustomobject]@{Name='Ocean';Label='Ocean'})
$n=Get-YumThemeNoteState -Selected 'Dark' -Saved 'Dark' -Running 'Dark' -Cards $cards; Assert-That ($n.Note -eq 'In use: Dark.' -and -not $n.Bar) 'Nothing pending.'
$n=Get-YumThemeNoteState -Selected 'Light' -Saved 'Dark' -Running 'Dark' -Cards $cards; Assert-That ($n.Note -eq 'Light - press Apply to use it.' -and -not $n.Bar) 'Picked, not applied.'
$n=Get-YumThemeNoteState -Selected 'Light' -Saved 'Light' -Running 'Dark' -Cards $cards; Assert-That ($n.Note -eq 'Saved: Light (shows after a restart). Showing now: Dark.' -and $n.Bar -eq 'Light is saved - it shows after YUMRAM restarts.') 'Saved, shows after a restart.'
$n=Get-YumThemeNoteState -Selected 'Ocean' -Saved 'Light' -Running 'Dark' -Cards $cards; Assert-That ($n.Note -eq 'Ocean - press Apply to use it.' -and $n.Bar) 'Another pick while one waits for a restart.'
# Update-YumThemeNotes fills the page's two places from the saved config.
$lb2=New-Object System.Windows.Controls.ListBox; $lb2.ItemsSource=$cards; $lb2.SelectedIndex=1
$tn2=New-Object System.Windows.Controls.TextBlock; $bt2=New-Object System.Windows.Controls.TextBlock; $bb2=New-Object System.Windows.Controls.Border
$lb2.Tag=@{Note=$tn2;Running='Dark';Bar=$bb2;BarText=$bt2}
$keepTheme=$script:Yum.Config['Theme']; $script:Yum.Config['Theme']='Light'
try{ [void](Update-YumThemeNotes -List $lb2) }finally{ $script:Yum.Config['Theme']=$keepTheme }
Assert-That ($tn2.Text -eq 'Saved: Light (shows after a restart). Showing now: Dark.' -and [string]$bb2.Visibility -eq 'Visible' -and $bt2.Text -eq 'Light is saved - it shows after YUMRAM restarts.') ('Update-YumThemeNotes: {0} / {1}' -f $tn2.Text,$bt2.Text)
$sx2=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Settings.xaml'))
Assert-That ($sx2 -match '<ListBox\.ItemContainerStyle>[\s\S]{0,900}<ControlTemplate TargetType="ListBoxItem"><ContentPresenter') 'No default list highlight (hover, focus, selection): the card shows its own.'

'GameShortcutAndThemeTest passed.'
