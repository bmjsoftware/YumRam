#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3: the Guard's question counts as "in front" only while Windows says so. The buttons work after one quiet second
# in front; coming to the front starts that second anew, also when a press is what brought the window there. So presses
# that begin while another program is in front, and keep coming, answer nothing. No window is opened here: the clock
# stands (Shift moves it) and the test says what Windows would answer.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'App\Bootstrap.ps1'); Initialize-YumConfig
$script:Yum.Config.Logging=$false
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
function New-St { return @{Watch=(New-Object Diagnostics.Stopwatch);Shift=0;Since=0;Active=$false;Ready=$false;Press=$false;PressOk=$false;Hwnd=[IntPtr]::Zero;InFront=$false;FrontCheck=$null} }
function Press([hashtable]$St){ $ok=Test-YumRansomReady -St $St -Press; $St.Press=$true; $St.PressOk=$ok; $click=Test-YumRansomClick -St $St; $St.Press=$false; return $click }   # what the window does with one press

# 1. Shown while another program is in front: the window is told it is active, Windows says it is not in front.
$script:front=$false
$st=New-St; $st.FrontCheck={ $script:front }
Set-YumRansomActive -St $st -Active $true
foreach($t in 250,500,750,1000,5000,15000){ $st.Shift=$t; [void](Update-YumRansomInFront -St $st) }   # the watch, for 15 seconds
Assert-That (-not (Test-YumRansomReady -St $st)) 'Fifteen seconds on top but never in front: the buttons don''t work.'
Assert-That (-not (Test-YumRansomClick -St $st)) 'A button pressed by a program (no key, no click) counts for nothing then.'
Assert-That (-not (Press $st)) 'A press while another program is in front counts for nothing.'

# 2. A click lands on an answer and brings the window to the front in one go; clicks keep coming, four a second.
$script:front=$true
$hits=0; foreach($i in 0..13){ $st.Shift=15000+250*$i; if(Press $st){ $hits++ } }
Assert-That ($hits -eq 0) ('Fourteen clicks that began while it wasn''t in front answer nothing. Counted: {0}' -f $hits)
Assert-That (-not $st.Ready) 'And the buttons still don''t work.'
# the same when the watch saw the change a moment before the click
$st2=New-St; $st2.FrontCheck={ $script:front }; $script:front=$false; Set-YumRansomActive -St $st2 -Active $true
$st2.Shift=15000; [void](Update-YumRansomInFront -St $st2); $script:front=$true; $st2.Shift=15010; [void](Update-YumRansomInFront -St $st2)
$st2.Shift=15020; Assert-That (-not (Press $st2)) 'The watch noticed first: the click still counts for nothing.'

# 3. After one quiet second in front they work - the person can always answer.
$st.Shift=15000+250*13+1000; Assert-That (Press $st) 'One quiet second after the last press: the next press counts.'
$st3=New-St; $st3.FrontCheck={ $true }; Set-YumRansomActive -St $st3 -Active $true; $st3.Shift=100; [void](Update-YumRansomInFront -St $st3)
$st3.Shift=1099; Assert-That (-not (Test-YumRansomReady -St $st3)) 'In front from the start: not before the second is over (counted from when Windows said so).'
$st3.Shift=1100; Assert-That (Test-YumRansomReady -St $st3) 'In front from the start: after one second the buttons work.'
Assert-That (Test-YumRansomClick -St $st3) 'Then a screen reader''s press counts too.'

# 4. Another program comes to the front: at once no more, and a new second after coming back.
$script:front=$false; $st3.FrontCheck={ $script:front }
Assert-That (-not (Press $st3)) 'Another program is in front (the watch has not looked yet): a press counts for nothing.'
Assert-That (-not $st3.Ready) 'The buttons are off again.'
$script:front=$true; $st3.Shift=9000; Assert-That (-not (Press $st3)) 'Back in front by a press: that press counts for nothing.'
$st3.Shift=9999; Assert-That (-not (Test-YumRansomReady -St $st3)) 'Not yet a second.'
$st3.Shift=10000; Assert-That (Test-YumRansomReady -St $st3) 'A quiet second later they work again.'

# 5. What Windows is asked. No handle yet, or a state from before this change: the window's own word counts, as before.
$old=@{Watch=(New-Object Diagnostics.Stopwatch);Shift=5000;Since=0;Active=$false;Ready=$false;Press=$false;PressOk=$false}
Assert-That (Test-YumRansomInFront -St $old) 'Without a handle the window''s own word counts.'
Set-YumRansomActive -St $old -Active $true; $old.Shift=6000; Assert-That (Test-YumRansomReady -St $old) 'And the second runs from when it was activated, as before.'
$zero=New-St; Assert-That (Test-YumRansomInFront -St $zero) 'A handle of zero is no handle.'
Set-YumRansomActive -St $zero -Active $true; $zero.Shift=999; Assert-That (-not (Test-YumRansomReady -St $zero)) 'No handle yet: still one second.'
$zero.Shift=1000; Assert-That (Test-YumRansomReady -St $zero) 'No handle yet: the second runs from when the window was activated.'
if('YumRamNative' -as [type]){
    $far=New-St; $far.Hwnd=[IntPtr]1   # no window has this handle, so it is never the one in front
    Assert-That (-not (Test-YumRansomInFront -St $far)) 'A window that Windows doesn''t name as the one in front is not in front.'
    Set-YumRansomActive -St $far -Active $true; $far.Shift=60000
    Assert-That (-not (Press $far)) 'Asked for real: active for a minute but not in front, a press counts for nothing.'
}else{ throw 'FAIL: the type that asks Windows which window is in front is missing.' }

# 6. The window gives its handle, looks four times a second, and stops looking when it closes.
$src=[IO.File]::ReadAllText((Join-Path $repoRoot 'Core\RansomGuard.ps1'))
Assert-That ($src.Contains('$s.Tag.Hwnd=$h; [YumFlashNative]::HideClose($h)')) 'The window hands over its handle before anything else is done with it.'
Assert-That ($src.Contains('$t.Interval=[TimeSpan]::FromMilliseconds(250); $t.Tag=$s.Tag; $t.Add_Tick({param($x,$y) try{ [void](Update-YumRansomInFront -St $x.Tag) }catch{} }); $s.Tag.FrontWatch=$t; $t.Start()')) 'It looks four times a second.'
Assert-That ($src.Contains('if($s.Tag.FrontWatch){ $s.Tag.FrontWatch.Stop() }')) 'It stops looking when the window closes.'
Assert-That ($src.Contains('if(-not (Update-YumRansomInFront -St $St)){ return $false }')) 'Every press asks Windows first.'

Write-Host 'GuardQuestionFrontTest: PASS'
