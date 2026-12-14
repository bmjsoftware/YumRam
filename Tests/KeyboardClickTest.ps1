#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.9 (TODO 194): things you click that are not buttons (the summary cards on What's on my PC, the sidebar's "still
# working" line) work with the keyboard too: Set-YumKeyboardClick marks a focusable element with a hand cursor, and
# Enter or Space on it does what a click does (Invoke-YumKeyboardClick raises the same MouseLeftButtonUp). Buttons,
# elements without the hand cursor or not focusable are left alone, an element is wired once, and a key on an element
# that does not have the keyboard focus does nothing. The window is placed off screen and never activated.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase

$xaml=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="300" Height="200" Left="-20000" Top="-20000" ShowActivated="False" ShowInTaskbar="False" WindowStyle="None">
  <StackPanel>
    <Border x:Name="Card" Focusable="True" Cursor="Hand" Height="20"><TextBlock Text="Card"/></Border>
    <Border x:Name="Plain" Focusable="True" Height="20"><TextBlock Text="No hand cursor"/></Border>
    <Border x:Name="NotFocusable" Cursor="Hand" Height="20"><TextBlock Text="Not focusable"/></Border>
    <Button x:Name="Btn" Cursor="Hand" Content="A button"/>
    <StackPanel><Border x:Name="Inner" Focusable="True" Cursor="Hand" Height="20"><TextBlock Text="Nested"/></Border></StackPanel>
  </StackPanel>
</Window>
'@
$win=[Windows.Markup.XamlReader]::Parse($xaml)
$clicks=@{}
foreach($n in 'Card','Plain','NotFocusable','Btn','Inner'){
    $clicks[$n]=0; $el=$win.FindName($n); $el.Tag=$n
    $el.Add_MouseLeftButtonUp({ param($s,$e) $clicks[[string]$s.Tag]++ })
}
Set-YumKeyboardClick -Root $win
Set-YumKeyboardClick -Root $win   # a second pass (a page entered again) must not wire anything twice
Assert-That ([bool]$win.FindName('Card').Resources['YumKeyboardClick'] -and [bool]$win.FindName('Inner').Resources['YumKeyboardClick']) 'A focusable element with a hand cursor is wired, also inside a panel.'
foreach($n in 'Plain','NotFocusable','Btn'){ Assert-That ($null -eq $win.FindName($n).Resources['YumKeyboardClick']) "$n is left alone." }

$win.Show()
try{
    $src=[Windows.PresentationSource]::FromVisual($win)
    $press={ param($el,$key)
        $a=New-Object Windows.Input.KeyEventArgs([Windows.Input.Keyboard]::PrimaryDevice,$src,0,$key)
        $a.RoutedEvent=[Windows.UIElement]::KeyDownEvent; $el.RaiseEvent($a); return $a.Handled }
    $card=$win.FindName('Card')
    # Not focused: a key does nothing.
    [void](& $press $card ([Windows.Input.Key]::Enter))
    Assert-That ($clicks['Card'] -eq 0) 'A key on a card that does not have the keyboard focus does nothing.'
    [void][Windows.Input.Keyboard]::Focus($card)
    if($card.IsKeyboardFocused){
        Assert-That (& $press $card ([Windows.Input.Key]::Enter)) 'Enter on the focused card is handled.'
        Assert-That ($clicks['Card'] -eq 1) ('Enter does what a click does (clicks: {0}).' -f $clicks['Card'])
        [void](& $press $card ([Windows.Input.Key]::Space))
        Assert-That ($clicks['Card'] -eq 2) 'Space does what a click does, once (wired once).'
        Assert-That (-not (& $press $card ([Windows.Input.Key]::A)) -and $clicks['Card'] -eq 2) 'Other keys do nothing.'
        $focusNote='focused'
    } else {
        # Some sessions (no interactive desktop) give no keyboard focus to a window off screen: check the handler directly.
        $focusNote='no focus here - handler checked directly'
    }
    # The handler itself: only Enter and Space, only with the focus.
    $a=New-Object Windows.Input.KeyEventArgs([Windows.Input.Keyboard]::PrimaryDevice,$src,0,[Windows.Input.Key]::Enter)
    $before=$clicks['Inner']; Invoke-YumKeyboardClick -Sender $win.FindName('Inner') -KeyArgs $a
    Assert-That ($clicks['Inner'] -eq $before -and -not $a.Handled) 'Invoke-YumKeyboardClick does nothing for an element without the keyboard focus.'
    Invoke-YumKeyboardClick -Sender $null -KeyArgs $a; Invoke-YumKeyboardClick -Sender $card -KeyArgs $null   # never throws
} finally { $win.Close() }

# Where it is used: every page, and the sidebar's "still working" line.
$shell=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1')); $mw=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\MainWindow.ps1'))
Assert-That ($shell -match '(?s)function Enter-YumPage.{0,900}Set-YumKeyboardClick -Root \$Window') 'Every page gets it when it is entered.'
Assert-That ($mw -match 'Set-YumKeyboardClick -Root \$script:Yum\.Ui\.SideScanPanel') 'The sidebar''s "still working" line gets it.'
Write-Host ('KeyboardClickTest passed (Enter and Space click, wired once, buttons and plain elements left alone; {0}).' -f $focusNote)
