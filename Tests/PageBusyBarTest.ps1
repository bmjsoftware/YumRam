#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.30.0 (owner report 2026-12-14, Reclaim center: "loading bar throw words and numbers"; root cause found by QA with
# qa\busybar\busybar.ps1): until 5.29 one shared loading bar was laid over every page by measuring the page, and the shell
# only moved or hid it for the persistent pages - leave a busy page (Updates) for Reclaim center, What's running, Settings,
# About or the Overview and it stayed there, over that page's cards and numbers. Now each page that can show the bar has
# its own (x:Name="PageBusy", style PageBusy) in a strip of its own layout, and Update-YumPageBusyUi shows only the bar of
# the page on screen while it works (QA must-pass M1a-c).
# How: the REAL main window and page XAML, laid out on a real window handle that is NEVER shown (no WS_VISIBLE, far
# offscreen) - WPF's IsVisible is only true under a presentation source, and without it every overlap check would pass
# without testing anything (QA's first run did exactly that; checked below). Pages are moved into the page host the way
# Enter-YumPage does it, page changes go through the real Set-YumHostContent, the bars through the real
# Update-YumPageBusyUi; only "is this page working" (Get-YumPageBusyInfo) is stubbed. A test config folder in %TEMP%. It
# never runs App\YUMRAM.ps1 or a page's Show- function: no page work, workers, tray, task or network.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repoRoot=Split-Path -Parent $PSScriptRoot
function Assert-That([bool]$Condition,[string]$Message){ if(-not $Condition){ throw "FAIL: $Message" } }
$script:BarTmp=Join-Path $env:TEMP ('yum-pagebusy-'+[guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $script:BarTmp | Out-Null
try{
. (Join-Path $repoRoot 'App\Bootstrap.ps1')
$script:RealRuntime=${function:New-YumRamRuntime}; function New-YumRamRuntime { $r=& $script:RealRuntime; $r.ConfigDirectory=$script:BarTmp; return $r }
Initialize-YumConfig; $script:Yum.Config.Logging=$false; $script:Yum.ConfigDirectory=$script:BarTmp
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml

# ---------- the pieces are where they should be
$shellText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Shell.ps1'))
$mwText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml'))
$themeText=[IO.File]::ReadAllText((Join-Path $repoRoot 'UI\Xaml\Theme.xaml'))
Assert-That ($mwText -notmatch 'x:Name="PageBusyBar"') 'The main window has no shared loading bar any more.'
foreach($f in @(Get-ChildItem (Join-Path $repoRoot 'UI'),(Join-Path $repoRoot 'App'),(Join-Path $repoRoot 'Core') -Recurse -Include *.ps1,*.xaml -File)){
    $t=[IO.File]::ReadAllText($f.FullName)
    Assert-That ($t -notmatch '(?<!Get-Yum)PageBusyBar\b' -and $t -notmatch 'Set-YumPageBusyBarPlace') ('No code uses the shared bar or its placement any more ({0}).' -f $f.Name)
}
$st=[regex]::Match($themeText,'(?s)<Style x:Key="PageBusy" TargetType="ProgressBar"[^>]*>.*?</Style>').Value
Assert-That ($st -and $st -match '<Setter Property="Visibility" Value="Hidden"/>') 'Theme.xaml has the PageBusy style, Hidden when idle (the strip stays reserved).'
Assert-That ($shellText -match "if\(\`$Key -in 'Intelligence','Health'\)\{ \`$own=\`$true \}") 'Health check and What''s on my PC always show their own progress (no page bar needed there).'
$ownOnly=@('Health','Intelligence')
# every page key and its XAML, from the shell's own list (the Show- functions are read, never called)
$pageXaml=[ordered]@{}
foreach($m in [regex]::Matches([regex]::Match($shellText,'(?s)function Invoke-YumPageFunction \{.*?\n\}').Value,"'(\w+)'\{(Show-Yum\w+)\}")){
    $body=(Get-Command $m.Groups[2].Value -CommandType Function).ScriptBlock.ToString()
    $xf=[regex]::Match($body,'UI\\Xaml\\(\w+\.xaml)').Groups[1].Value
    if(-not $xf -and (Test-Path (Join-Path $repoRoot ('UI\Xaml\{0}.xaml' -f $m.Groups[1].Value)))){ $xf=$m.Groups[1].Value+'.xaml' }
    if($xf){ $pageXaml[$m.Groups[1].Value]=$xf }
}
foreach($k in 'ReclaimCenter','Processes','About','Startup','Updates','Security','Vpn','Diagnostics'){ Assert-That ($pageXaml.Contains($k)) "The page list has $k." }
$barPages=@()
foreach($k in $script:YumPersistentPages){
    if($ownOnly -contains $k){ continue }
    Assert-That ($pageXaml.Contains($k)) "Persistent page $k has its XAML."
    $x=[IO.File]::ReadAllText((Join-Path $repoRoot ('UI\Xaml\'+$pageXaml[$k])))
    $n=[regex]::Matches($x,'<ProgressBar x:Name="PageBusy" Style="\{StaticResource PageBusy\}"').Count
    Assert-That ($n -eq 1) ('{0} has exactly one loading bar of its own (found {1}).' -f $k,$n)
    $barPages+=$k
}
foreach($k in @($pageXaml.Keys)){ if($script:YumPersistentPages -notcontains $k){ Assert-That ([IO.File]::ReadAllText((Join-Path $repoRoot ('UI\Xaml\'+$pageXaml[$k]))) -notmatch 'x:Name="PageBusy"') "$k never works in the background, so it has no page bar." } }

# ---------- the real Get-YumPageBusyInfo: a page with its own progress never gets the page bar
$script:Yum.Pages=@{}
$hw=New-Object System.Windows.Window; $hw.Tag=@{Busy=$true}
$uw=New-Object System.Windows.Window; $uw.Tag=@{Busy=$true;Ui=@{}}
$script:Yum.Pages['Health']=@{Key='Health';Window=$hw}; $script:Yum.Pages['Updates']=@{Key='Updates';Window=$uw}
Assert-That ([bool](Get-YumPageBusyInfo -Key 'Health').OwnBar) 'Health check working: its own bar.'
Assert-That (-not [bool](Get-YumPageBusyInfo -Key 'Updates').OwnBar) 'Updates working: the page bar.'
$uw.Tag=@{Busy=$false;Ui=@{}}; Assert-That ($null -eq (Get-YumPageBusyInfo -Key 'Updates')) 'Updates idle: no bar.'
Assert-That ($null -eq (Get-YumPageBusyBar -Key 'Startup')) 'A page that is not open has no bar.'
$script:Yum.Pages=@{}

# ---------- the main window and every page, on a hidden window handle
function Read-Win([string]$Path){ [xml]$x=Read-YumXamlText -Path $Path; return [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x)) }
function Move-Content($Window){ $c=$Window.Content; $Window.Content=$null
    if($null -ne $Window.Resources -and $c -is [System.Windows.FrameworkElement]){ foreach($rk in @($Window.Resources.Keys)){ if(-not $c.Resources.Contains($rk)){ $c.Resources[$rk]=$Window.Resources[$rk] } } }
    return $c }
function Invoke-Pass([double]$W,[double]$H){ for($i=0;$i -lt 3;$i++){ $script:hostB.Measure((New-Object Windows.Size $W,$H)); $script:hostB.Arrange((New-Object Windows.Rect 0,0,$W,$H)); $script:hostB.UpdateLayout() } }
function Get-Rect($el){ try{ $p=$el.TransformToAncestor($script:root).Transform((New-Object Windows.Point 0,0)); return New-Object Windows.Rect $p.X,$p.Y,$el.ActualWidth,$el.ActualHeight }catch{ return $null } }
function Get-Shown([string]$Name){
    # every element of that name that is on screen now (anywhere in the main window)
    $out=New-Object System.Collections.Generic.List[object]; $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue($script:root)
    while($q.Count){ $el=$q.Dequeue(); if($el -is [System.Windows.UIElement] -and -not $el.IsVisible){ continue }
        if($el -is [System.Windows.FrameworkElement] -and $el.Name -eq $Name){ $out.Add($el) }
        $c=[System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); for($i=0;$i -lt $c;$i++){ $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($el,$i)) } }
    return ,$out
}
function Get-Hits($Bar,$PageRoot){
    # what a user reads or presses - visible text, buttons, summary cards - that the bar's rectangle crosses, inside the
    # part of the page that is on screen (touching edges is fine)
    $br=Get-Rect $Bar; if($null -eq $br -or $br.Height -le 0){ return @() }
    $vp=if($script:pageHost.IsVisible){ Get-Rect $script:pageScroll }else{ Get-Rect $script:overview }
    $hits=New-Object System.Collections.Generic.List[string]; $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue($PageRoot)
    while($q.Count){ $el=$q.Dequeue()
        if([object]::ReferenceEquals($el,$Bar)){ continue }
        if($el -is [System.Windows.UIElement] -and -not $el.IsVisible){ continue }
        $kind=$null
        if($el -is [System.Windows.Controls.TextBlock] -and ([string]$el.Text).Trim()){ $tx=(([string]$el.Text).Trim() -replace '\s+',' '); $kind='text "'+$tx.Substring(0,[Math]::Min(40,$tx.Length))+'"' }
        elseif($el -is [System.Windows.Controls.Button]){ $kind='button' }
        elseif($el -is [System.Windows.FrameworkElement] -and $el.Parent -is [System.Windows.Controls.Primitives.UniformGrid]){ $kind='card' }
        if($kind){ $r=Get-Rect $el
            if($null -ne $r -and $r.Width -gt 0 -and $r.Height -gt 0){ $r.Intersect($vp)
                if(-not $r.IsEmpty){ $i=[Windows.Rect]::Intersect($br,$r); if(-not $i.IsEmpty -and $i.Height -gt 0.5 -and $i.Width -gt 0.5){ $hits.Add(('{0} at y {1:N0}-{2:N0}' -f $kind,$r.Top,$r.Bottom)) } } } }
        $c=[System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); for($i=0;$i -lt $c;$i++){ $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($el,$i)) } }
    return @($hits | Select-Object -Unique)
}
function Get-Layout($PageRoot){
    # where every visible text and card is (to prove that showing the bar moves nothing)
    $o=New-Object System.Collections.Generic.List[string]; $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue($PageRoot)
    while($q.Count){ $el=$q.Dequeue(); if($el -is [System.Windows.UIElement] -and -not $el.IsVisible){ continue }
        if($el -is [System.Windows.Controls.TextBlock] -or ($el -is [System.Windows.FrameworkElement] -and $el.Parent -is [System.Windows.Controls.Primitives.UniformGrid])){ $r=Get-Rect $el; if($null -ne $r){ $o.Add(('{0:N1},{1:N1},{2:N1},{3:N1}' -f $r.X,$r.Y,$r.Width,$r.Height)) } }
        $c=[System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); for($i=0;$i -lt $c;$i++){ $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($el,$i)) } }
    return ($o -join ';')
}

$mw=Read-Win (Join-Path $repoRoot 'UI\Xaml\MainWindow.xaml')
$minW=[double]$mw.MinWidth; $minH=[double]$mw.MinHeight
$script:root=Move-Content $mw
$script:hostB=New-Object System.Windows.Controls.Border; $script:hostB.Child=$script:root; $script:hostB.UseLayoutRounding=$true
$hp=New-Object System.Windows.Interop.HwndSourceParameters 'yum-pagebusy-test'; $hp.WindowStyle=[int]0x80000000; $hp.PositionX=-32000; $hp.PositionY=-32000; $hp.Width=1920; $hp.Height=1080
$script:hwnd=New-Object System.Windows.Interop.HwndSource $hp; $script:hwnd.RootVisual=$script:hostB
[System.Windows.Documents.TextElement]::SetFontFamily($script:hostB,$mw.FontFamily); [System.Windows.Documents.TextElement]::SetFontSize($script:hostB,$mw.FontSize); [System.Windows.Documents.TextElement]::SetForeground($script:hostB,$mw.Foreground)
$script:pageHost=$mw.FindName('PageHost'); $script:overview=$mw.FindName('OverviewPage'); $script:pageScroll=$mw.FindName('PageScroll')
$ui=@{}; foreach($m in [regex]::Matches($mwText,'x:Name="(\w+)"')){ $o=$mw.FindName($m.Groups[1].Value); if($null -ne $o){ $ui[$m.Groups[1].Value]=$o } }
$script:Yum.Ui=$ui; $script:Yum.Window=$mw; $script:Yum.Pages=@{}
# Each page loaded once, its content kept like a persistent page's (a page change only swaps the content).
$page=@{}
foreach($k in @($pageXaml.Keys)){
    $w=Read-Win (Join-Path $repoRoot ('UI\Xaml\'+$pageXaml[$k])); $c=Move-Content $w
    foreach($kv in @(@('Available','7.14 GB'),@('Standby','3.20 GB'),@('Free','1.02 GB'),@('Potential','512 MB'),@('LastGain','0.84 GB'))){ $e=$w.FindName($kv[0]); if($e -is [System.Windows.Controls.TextBlock]){ $e.Text=$kv[1] } }
    $page[$k]=@{Window=$w;Content=$c}
    $script:Yum.Pages[$k]=@{Key=$k;Window=$w;Content=$c;Persistent=($script:YumPersistentPages -contains $k);Leaving=$false;Frame=$null}
}
$script:RealBusyInfo=${function:Get-YumPageBusyInfo}
$script:BusyKey=''
function Get-YumPageBusyInfo { param([string]$Key) if($Key -and $Key -eq $script:BusyKey){ return [pscustomobject]@{Key=$Key;Title=$Key;Text='Working';Percent=-1;OwnBar=($ownOnly -contains $Key)} }; return $null }
function Show-Page([string]$Key){ if($Key -eq 'Overview'){ Set-YumHostContent -Key 'Overview' -Content $null }else{ Set-YumHostContent -Key $Key -Content $page[$Key].Content } }
function Set-LongText([string]$Key){ $Window=$page[$Key].Window
    # what the page fills in once it has read things: every named wrapping line gets a long sentence, every card number a value
    foreach($m in [regex]::Matches([IO.File]::ReadAllText((Join-Path $repoRoot ('UI\Xaml\'+$pageXaml[$Key]))),'<TextBlock x:Name="(\w+)"')){
        $e=$Window.FindName($m.Groups[1].Value); if($e -isnot [System.Windows.Controls.TextBlock]){ continue }
        if($e.TextWrapping -eq 'Wrap' -and -not ([string]$e.Text).Trim()){ $e.Text='No reclaim yet - press the button to see what YUMRAM finds. This line is long so that it wraps on a narrow window, twice.' }
        elseif($m.Groups[1].Value -like 'Sum*' -and ([string]$e.Text) -match '^(--|-|)$'){ $e.Text='1,234 (12.5 GB)' } }
}

$sizes=@(@{L='min window';W=$minW;H=$minH},@{L='1366x768';W=1366;H=728},@{L='1280x720 150%';W=1280;H=688},@{L='1920x1080';W=1920;H=1040})
$fails=New-Object System.Collections.Generic.List[string]; $checks=0; $sawVisible=0
function Test-Clean([string]$What,$Bar,$PageRoot){ $script:checks++; $h=@(Get-Hits $Bar $PageRoot); if($h.Count){ $script:fails.Add(('{0}: the bar crosses {1}' -f $What,(($h | Select-Object -First 3) -join '; '))) } }
foreach($sz in $sizes){
    try{ Set-YumSidebarCompact -Compact ($sz.W -lt 1000) }catch{}
    $W=$sz.W-16; $H=$sz.H-39
    # (1) each bar page working: its bar shows, under its cards (or header/tabs), crossing nothing - before and after its
    #     text arrives, scrolled, and after a resize to the smallest window - and showing it moves nothing on the page
    foreach($k in $barPages){
        $script:BusyKey=''; Show-Page $k; Invoke-Pass $W $H
        $bar=Get-YumPageBusyBar -Key $k; Assert-That ($null -ne $bar) "$k has its bar."
        Assert-That ($bar.Visibility -eq 'Hidden') "$k idle: its bar is hidden (not collapsed, so its strip stays)."
        $before=Get-Layout $page[$k].Content
        $script:BusyKey=$k; Update-YumPageBusyUi; Invoke-Pass $W $H
        Assert-That ($bar.Visibility -eq 'Visible' -and $bar.IsIndeterminate) "$k working: its bar shows, moving."
        if(-not $bar.IsVisible){ throw "FAIL: $k ($($sz.L)): the bar is set to Visible but WPF does not count it as on screen - the layout host is broken, so no overlap check below would mean anything." }
        $sawVisible++
        Assert-That ((Get-Layout $page[$k].Content) -eq $before) "$k ($($sz.L)): showing the bar moves nothing on the page (its strip was reserved)."
        $what="$k ($($sz.L))"; Test-Clean "$what, page just opened" $bar $page[$k].Content
        $ug=$null; $p=[System.Windows.Media.VisualTreeHelper]::GetParent($bar); $cnt=[System.Windows.Media.VisualTreeHelper]::GetChildrenCount($p)
        for($i=0;$i -lt $cnt;$i++){ $s=[System.Windows.Media.VisualTreeHelper]::GetChild($p,$i); if($s -is [System.Windows.Controls.Primitives.UniformGrid]){ $ug=$s } }
        if($null -ne $ug -and $ug.IsVisible){ $ur=Get-Rect $ug; $br=Get-Rect $bar; $right=$ur.Right+[double]$ug.Margin.Right
            Assert-That ($br.Top -ge $ur.Bottom-0.5) "${what}: the bar is under its cards (cards end at $([int]$ur.Bottom), bar starts at $([int]$br.Top))."
            Assert-That ([math]::Abs($br.Left-$ur.Left) -lt 1 -and [math]::Abs($br.Right-$right) -lt 1) "${what}: the bar lines up with its cards." }
        Set-LongText $k; Invoke-Pass $W $H; Update-YumPageBusyUi; Invoke-Pass $W $H; Test-Clean "$what, its text filled in" $bar $page[$k].Content
        if($script:pageScroll.ScrollableHeight -gt 0){
            foreach($off in 20,60,[math]::Min(200,$script:pageScroll.ScrollableHeight)){ $script:pageScroll.ScrollToVerticalOffset([math]::Min($off,$script:pageScroll.ScrollableHeight)); Invoke-Pass $W $H; Test-Clean "$what, scrolled $off px" $bar $page[$k].Content }
            $script:pageScroll.ScrollToTop(); Invoke-Pass $W $H }
        if($sz.L -ne 'min window'){ Invoke-Pass ($minW-16) ($minH-39); Test-Clean "$what, resized to the smallest window" $bar $page[$k].Content; Invoke-Pass $W $H }
        $script:BusyKey=''; Update-YumPageBusyUi; Invoke-Pass $W $H
        Assert-That ($bar.Visibility -eq 'Hidden' -and -not $bar.IsIndeterminate) "$k done: its bar is hidden and still."
    }
    # (2) leave a working page for EVERY other page (the Overview included): no page bar anywhere unless that page works;
    #     none once nothing works; back on the first page, its bar shows again only while it works
    foreach($from in @($barPages)+$ownOnly){
        foreach($to in @('Overview')+@($pageXaml.Keys)){
            if($to -eq $from){ continue }
            $script:BusyKey=$from; Show-Page $from; Invoke-Pass $W $H
            $shown=(Get-Shown 'PageBusy').Count
            if($ownOnly -contains $from){ if($shown){ $fails.Add("$from working ($($sz.L)): a page bar shows on top of its own progress") } }
            elseif($shown -ne 1){ $fails.Add("$from working ($($sz.L)): $shown page bars on screen (expected its own)") }
            Show-Page $to; Invoke-Pass $W $H; $checks++
            $s=Get-Shown 'PageBusy'; if($s.Count){ $fails.Add(('{0} working -> {1} ({2}): a page bar shows on {1} at y {3:N0}' -f $from,$to,$sz.L,(Get-Rect $s[0]).Top)) }
            $fb=Get-YumPageBusyBar -Key $from; if($null -ne $fb -and $fb.Visibility -ne 'Hidden'){ $fails.Add("$from working -> $to ($($sz.L)): $from's bar is still set to show") }
            $script:BusyKey=''; Update-YumPageBusyUi; Invoke-Pass $W $H; $checks++
            if((Get-Shown 'PageBusy').Count){ $fails.Add("$from finished while on $to ($($sz.L)): a page bar still shows") }
        }
        Show-Page $from; Invoke-Pass $W $H; $checks++
        if((Get-Shown 'PageBusy').Count){ $fails.Add("back on $from after it finished ($($sz.L)): its bar shows although nothing works") }
    }
}
Assert-That ($sawVisible -ge $barPages.Count*$sizes.Count) 'Every bar page was really on screen at every size (the checks tested something).'
Assert-That ($fails.Count -eq 0) ("The page loading bar: {0} of {1} checks failed:`n  {2}" -f $fails.Count,$checks,(($fails | Select-Object -First 25) -join "`n  "))
"PageBusyBarTest passed: {0} pages with their own bar, {1} window sizes, {2} checks (bars cross nothing, move nothing, and never show on another page)." -f $barPages.Count,$sizes.Count,$checks
}finally{
    try{ $script:hwnd.Dispose() }catch{}
    Remove-Item -LiteralPath $script:BarTmp -Recurse -Force -ErrorAction SilentlyContinue
}
