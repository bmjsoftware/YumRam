#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
if(-not (Get-Command Add-YumCompiledType -ErrorAction SilentlyContinue)){ . (Join-Path $PSScriptRoot '..\Core\TypeCache.ps1') }   # 5.15.9: compiled-helper cache
# 5.6: one-window shell.
# Every tool (What's using RAM, Reclaim Center, Intelligence, Settings, About) opens as a page inside the
# main window, selected from a left sidebar - the Windows 11 Task Manager / Fluent NavigationView pattern -
# instead of a stack of separate pop-up windows.
#
# How hosting works: each tool still builds its own Window from XAML (so its code is unchanged and it can
# still run stand-alone). Enter-YumPage moves that window's content into the main window's PageHost.
#  * Blocking pages (everything except Intelligence) used ShowDialog(); their click handlers rely on the
#    Show-* function staying on the stack. Enter-YumPage keeps that contract with a nested DispatcherFrame
#    that ends when the user leaves the page.
#  * Persistent pages keep working while you look at other pages and come back exactly as you left them
#    (WinUI NavigationCacheMode=Required). 5.18.2: every tool page with background work is persistent - user
#    report: "when you click off a page in the middle of a task the screen resets".
# Leaving a blocking page calls the tool window's Close(), so its Closed handlers (timers etc.) still run.
$script:YumPersistentPages=@('Health','Intelligence','Diagnostics','DiskCleanup','Security','Vpn','Updates','Uninstaller','Startup','WindowsBloat')

function Test-YumShellAvailable {
    try{ return ($null -ne $script:Yum.Ui -and $script:Yum.Ui.Contains('PageHost') -and $null -ne $script:Yum.Ui['PageHost'] -and $null -ne $script:Yum.Window -and $script:Yum.Window.IsLoaded) }catch{ return $false }
}

function Get-YumPageTitle {
    param([string]$Key)
    switch($Key){
        'Overview'{'Overview'};'Health'{'Health check'};'Processes'{"What's running"};'ReclaimCenter'{'Reclaim Center'};'Startup'{'Startup apps'};'WindowsBloat'{'Windows bloat'};'DiskCleanup'{'Disk cleanup'};'Uninstaller'{'Uninstall programs'};'Security'{'Security'};'Vpn'{'VPN'};'Updates'{'Updates'};'Intelligence'{"What's on my PC"};'Settings'{'Settings'};'About'{'About'}
        default{$Key}
    }
}

function Update-YumNavSelection {
    param([string]$Key)
    foreach($k in @('NavOverview','Health','Processes','ReclaimCenter','Startup','WindowsBloat','DiskCleanup','Uninstaller','Security','Vpn','Updates','Intelligence','Diagnostics','Settings','About')){
        try{
            $b=$script:Yum.Ui[$k]; if($null -eq $b){continue}
            $pageKey=if($k -eq 'NavOverview'){'Overview'}else{$k}
            $b.Tag=if($pageKey -eq $Key){'Selected'}else{$null}
        }catch{}
    }
}

function Set-YumHostContent {
    param([string]$Key,$Content)
    $ui=$script:Yum.Ui
    $script:Yum.CurrentPage=$Key
    Update-YumNavSelection -Key $Key
    if($Key -eq 'Overview' -or $null -eq $Content){
        $ui.PageHost.Content=$null
        $ui.PageHost.Visibility=[System.Windows.Visibility]::Collapsed
        $ui.OverviewPage.Visibility=[System.Windows.Visibility]::Visible
        try{ Update-YumGraph }catch{}
    } else {
        $ui.OverviewPage.Visibility=[System.Windows.Visibility]::Collapsed
        try{ $ps=$script:Yum.Window.FindName('PageScroll'); if($null -ne $ps){ $ps.ScrollToTop() } }catch{}   # 5.28.8: each page starts at its top
        $ui.PageHost.Content=$Content
        $ui.PageHost.Visibility=[System.Windows.Visibility]::Visible
    }
    try{ $script:Yum.Window.Title=if($Key -eq 'Overview'){'YUMRAM'}else{'YUMRAM - '+(Get-YumPageTitle -Key $Key)} }catch{}
    try{ Update-YumPageBusyUi }catch{}
}

function Get-YumPageBusyInfo {
    # 5.18.2: is this page working in the background? One answer for every page, read from the page's own state
    # (no page has to report anything new except the counters it already keeps). $null = idle or not open.
    param([string]$Key)
    $p=$null; try{ $p=$script:Yum.Pages[$Key] }catch{}
    if($null -eq $p -or $null -eq $p.Window){ return $null }
    $st=$p.Window.Tag; if($null -eq $st){ return $null }
    $v=@{}
    foreach($n in 'Busy','ResearchBusy','Jobs','StoreLoading','ExtrasPs','DupPs','TidyPs','Usage','UpdateProc','Progress','Ui','ActivityStatus','ActivityDetail'){
        try{ $v[$n]=if($st -is [System.Collections.IDictionary]){ $st[$n] }else{ $st.$n } }catch{ $v[$n]=$null }
    }
    $proc=$false; try{ $proc=($null -ne $v.UpdateProc -and -not $v.UpdateProc.Proc.HasExited) }catch{}
    $busy=[bool]$v.Busy -or [bool]$v.ResearchBusy -or ([int]$v.Jobs -gt 0) -or [bool]$v.StoreLoading -or ($null -ne $v.ExtrasPs) -or ($null -ne $v.DupPs) -or ($null -ne $v.TidyPs) -or ($null -ne $v.Usage) -or $proc
    if(-not $busy){ return $null }
    $text=''
    try{ if($null -ne $v.ActivityDetail){ $text=([string]$v.ActivityStatus.Text+' - '+[string]$v.ActivityDetail.Text) } }catch{}
    if(-not $text){ try{ if($null -ne $v.Ui){ $text=[string]$v.Ui.Details.Text } }catch{} }
    if($null -ne $v.Usage -and -not ([bool]$v.Busy)){ try{ $text=[string]$v.Ui.UsageStatus.Text }catch{} }
    $pct=-1.0
    try{ $pr=$v.Progress; if($null -ne $pr -and -not [bool]$pr.Finished -and [int]$pr.Total -gt 0){ $pct=[math]::Min(99,100.0*([int]$pr.Done+0.15)/[int]$pr.Total) } }catch{}
    # 5.19.2 (user: "two loading bars - Intelligence has its own, which is better"): a page that is showing its own
    # progress bar right now does not get the shared one on top as well.
    $own=$false
    try{
        if($Key -in 'Intelligence','Health'){ $own=$true }
        elseif($null -ne $v.Ui){
            foreach($n in 'CleanProgress','ClamBar','ActBusy','BusyStrip'){ $c=$v.Ui[$n]; if($null -ne $c -and $c.Visibility -eq 'Visible'){ $own=$true } }
        }
    }catch{}
    return [pscustomobject]@{Key=$Key;Title=(Get-YumPageTitle -Key $Key);Text=$text;Percent=$pct;OwnBar=$own}
}

function Set-YumPageBusyBarPlace {
    # Puts the shared page loading bar in the gap under the page's row of summary cards (the first visible
    # UniformGrid of cards), lined up with them. Pages without cards keep it at the top.
    param($Bar)
    $root=$Bar.Parent; if($null -eq $root){ return }
    $found=$null; $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue($root); $n=0
    while($q.Count -and $n -lt 4000){
        $el=$q.Dequeue(); $n++
        if($el -is [System.Windows.Controls.Primitives.UniformGrid] -and $el.IsVisible -and $el.ActualHeight -gt 40 -and $el.ActualWidth -gt 400){ $found=$el; break }
        $c=[System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); for($i=0;$i -lt $c;$i++){ $q.Enqueue([System.Windows.Media.VisualTreeHelper]::GetChild($el,$i)) }
    }
    if($null -eq $found){ $Bar.Margin='20,4,20,0'; return }
    $pt=$found.TransformToAncestor($root).Transform((New-Object System.Windows.Point(0,0)))
    $gap=[double]$found.Margin.Bottom; if($gap -lt 6){ $gap=12 }
    $right=[math]::Max(0,$root.ActualWidth-($pt.X+$found.ActualWidth)-[math]::Min(0,[double]$found.Margin.Right))   # cards rows use a negative right margin to cancel the last card's gap
    $Bar.Margin=New-Object System.Windows.Thickness($pt.X,[math]::Round($pt.Y+$found.ActualHeight+($gap-$(if([double]::IsNaN($Bar.Height)){6}else{$Bar.Height}))/2),$right,0)
}
function Update-YumPageBusyUi {
    # Same loading bar, same place, every page: a strip at the top of the page while the page on screen works;
    # a dot after the sidebar name of every other page that is still working; the sidebar panel says what.
    $ui=$script:Yum.Ui; if($null -eq $ui){ return }
    $cur=[string]$script:Yum.CurrentPage
    if($null -eq $script:Yum['NavLabels']){ $script:Yum.NavLabels=@{} }
    $other=$null
    foreach($k in $script:YumPersistentPages){
        $info=Get-YumPageBusyInfo -Key $k
        if($k -eq $cur){
            $bar=$ui['PageBusyBar']
            if($null -ne $bar){
                if($null -eq $info -or [bool]$info.OwnBar){ if($bar.Visibility -ne 'Collapsed'){ $bar.Visibility='Collapsed' } }
                else{
                    try{ Set-YumPageBusyBarPlace -Bar $bar }catch{}   # 5.27.4 (user): under the summary cards, above the list that is loading
                    $bar.Visibility='Visible'
                    if($info.Percent -ge 0){ $bar.IsIndeterminate=$false; $bar.Value=$info.Percent }else{ if(-not $bar.IsIndeterminate){ $bar.IsIndeterminate=$true } }
                }
            }
        } elseif($null -ne $info -and $null -eq $other -and $k -ne 'Intelligence'){ $other=$info }
        # Dot after the page name while it works out of sight.
        try{
            $b=$ui[$k]; if($null -eq $b){ continue }
            $lbl=$b.Content.Children[1]
            if(-not $script:Yum.NavLabels.ContainsKey($k)){ $script:Yum.NavLabels[$k]=[string]$lbl.Text }
            $want=if($null -ne $info -and $k -ne $cur){ $script:Yum.NavLabels[$k]+'  •' }else{ $script:Yum.NavLabels[$k] }
            if($lbl.Text -ne $want){ $lbl.Text=$want }
            if($null -eq $script:Yum['NavTips']){ $script:Yum.NavTips=@{} }
            if(-not $script:Yum.NavTips.ContainsKey($k)){ $script:Yum.NavTips[$k]=$b.ToolTip }
            $b.ToolTip=if($null -ne $info -and $k -ne $cur){ '{0} is still working: {1}' -f $info.Title,$info.Text }else{ $script:Yum.NavTips[$k] }
        }catch{}
    }
    $script:Yum.SideTaskOther=$other
}

# 5.28.4 (page audit): what an empty list says, page by page - what fills it and what empty means there - instead of
# one shared note. Key = page key, then the ListView's x:Name. The wording names the page's own buttons.
$script:YumEmptyListText=@{
    'Health'       =@{ Items=@('No results yet','Press Run health check. Anything that needs your attention is listed here with a fix button; an empty list after the check means everything looks fine.') }
    'Security'     =@{ Items=@('Nothing to report','Anything about virus protection, the firewall, updates or the network that needs your attention is listed here. Press Check again to look now.') }
    'DiskCleanup'  =@{ Junk=@('No junk listed','Press Check again to see how much space temporary files, caches and leftovers take. Nothing listed after a check means there is nothing worth cleaning.') }
    'ReclaimCenter'=@{ Items=@('Nothing reclaimed yet','Press Free RAM now. Every program YUMRAM trims is listed here with how much memory it gave back.') }
    'Startup'      =@{ Items=@('No startup programs listed','Programs that start by themselves when you sign in are listed here. Press Check again to look; an empty list means nothing extra starts with Windows.') }
    'Processes'    =@{ Items=@('No programs listed yet','The programs using the most memory or processor are listed here and refresh by themselves. If it stays empty, press Refresh.') }
    'Uninstaller'  =@{ Items=@('No programs listed','Installed programs are listed here after the check. Press Check again, and clear the search box if you typed in it.') }
    'Updates'      =@{ Items=@('No updates listed','Press Check again: program, driver, firmware and Windows updates are listed here. An empty list after a check means everything is up to date.') }
    'Vpn'          =@{ Items=@('No VPN yet','Press Connect to set up YUMRAM''s free VPN in one step, or add a WireGuard config of your own. Your VPNs are listed here.') }
    'WindowsBloat' =@{ Apps=@('No apps to remove','Preinstalled Windows apps that are safe to remove are listed here. Press Check again; an empty list means they are already gone.')
                      Settings=@('No settings listed','Windows settings for ads, tips and tracking are listed here, each with its own switch. Press Check again to look now.') }
    'Intelligence' =@{ IntelligenceResults=@('Nothing identified yet','Press Identify programs. Everything running or starting on this PC is identified and listed here; clear the search box if you typed in it.') }
}
function Set-YumEmptyListText {
    # Gives one list (Style CardList, UI\Xaml\Theme.xaml) its own empty-state words: a style based on the list's own,
    # whose "no items" trigger shows these words instead of the shared note.
    param([Parameter(Mandatory=$true)][System.Windows.Controls.ListView]$List,[string]$Title,[string]$Text)
    $muted=$List.TryFindResource('TextMuted'); $faint=$List.TryFindResource('TextFaint')
    $sp=New-Object System.Windows.Controls.StackPanel; $sp.Width=420
    $h=New-Object System.Windows.Controls.TextBlock; $h.Text=$Title; $h.FontSize=15; $h.FontWeight=[System.Windows.FontWeights]::SemiBold; $h.HorizontalAlignment='Center'; $h.TextWrapping='Wrap'; $h.TextAlignment='Center'; if($muted -is [System.Windows.Media.Brush]){ $h.Foreground=$muted }
    $b=New-Object System.Windows.Controls.TextBlock; $b.Text=$Text; $b.FontSize=12; $b.TextWrapping='Wrap'; $b.TextAlignment='Center'; $b.Margin='0,4,0,0'; if($faint -is [System.Windows.Media.Brush]){ $b.Foreground=$faint }
    [void]$sp.Children.Add($h); [void]$sp.Children.Add($b)
    $vb=New-Object System.Windows.Media.VisualBrush($sp); $vb.Stretch='None'; $vb.AlignmentX='Center'; $vb.AlignmentY='Center'
    $st=New-Object System.Windows.Style([System.Windows.Controls.ListView],$List.Style)
    $tr=New-Object System.Windows.Trigger; $tr.Property=[System.Windows.Controls.ItemsControl]::HasItemsProperty; $tr.Value=$false
    $tr.Setters.Add((New-Object System.Windows.Setter([System.Windows.Controls.Control]::BackgroundProperty,$vb)))
    $st.Triggers.Add($tr); $List.Style=$st
}
function Set-YumPageEmptyListTexts {
    param([string]$Key,$Window)
    $map=$script:YumEmptyListText[$Key]; if($null -eq $map -or $null -eq $Window){ return }
    foreach($name in @($map.Keys)){
        try{ $lv=$Window.FindName($name); if($lv -is [System.Windows.Controls.ListView]){ Set-YumEmptyListText -List $lv -Title $map[$name][0] -Text $map[$name][1] } }catch{}
    }
}
# ---------------------------------------------------------------- lists that use the room they have (5.28.8, group 8)
# A list that does not scroll sideways has its columns sized in the XAML for the smallest window. Set-YumListFill keeps
# those widths as the smallest and gives the room a wider window adds to the list's widest column (the program name or
# what was found), so more of it shows instead of an empty strip on the right. Enter-YumPage runs it for every page.
function Update-YumListFill {
    param([System.Windows.Controls.ListView]$List)
    if($null -eq $List){ return }
    $st=$List.Resources['YumListFill']; $gv=$List.View
    if($null -eq $st -or $gv -isnot [System.Windows.Controls.GridView]){ return }
    $cols=$gv.Columns; if($cols.Count -ne $st.Base.Count){ return }
    $others=0.0; for($i=0;$i -lt $cols.Count;$i++){ if($i -ne $st.Fill){ $w=[double]$cols[$i].Width; if(-not [double]::IsNaN($w)){ $others+=$w } } }
    $bt=$List.BorderThickness; $pd=$List.Padding
    # 14 px: the thin vertical scroll bar (10 px, Theme.xaml) whether it shows or not, and the header row's own edge.
    $room=[double]$List.ActualWidth-$bt.Left-$bt.Right-$pd.Left-$pd.Right-14
    if($room -le 0){ return }
    $want=[math]::Floor([math]::Max([double]$st.Base[$st.Fill],$room-$others))
    if([math]::Abs([double]$cols[$st.Fill].Width-$want) -ge 1){ $cols[$st.Fill].Width=$want }
}
function Set-YumListFill {
    # Every list under -Root (a page's window or content) whose columns all have a width and that cannot scroll sideways.
    param($Root)
    if($null -eq $Root){ return }
    $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue($Root)
    while($q.Count){
        $el=$q.Dequeue()
        if($el -is [System.Windows.Controls.ListView]){
            $gv=$el.View
            if($gv -is [System.Windows.Controls.GridView] -and $gv.Columns.Count -gt 0 -and $null -eq $el.Resources['YumListFill'] -and
               [System.Windows.Controls.ScrollViewer]::GetHorizontalScrollBarVisibility($el) -eq [System.Windows.Controls.ScrollBarVisibility]::Disabled){
                $base=New-Object 'System.Collections.Generic.List[double]'; $fill=0; $ok=$true
                for($i=0;$i -lt $gv.Columns.Count;$i++){
                    $w=[double]$gv.Columns[$i].Width; if([double]::IsNaN($w)){ $ok=$false; break }
                    $base.Add($w); if($w -gt $base[$fill]){ $fill=$i }
                }
                if($ok){
                    $el.Resources['YumListFill']=@{Base=$base.ToArray();Fill=$fill}
                    $el.Add_SizeChanged({ param($s,$e) try{ Update-YumListFill -List $s }catch{} })
                    try{ Update-YumListFill -List $el }catch{}
                }
            }
            continue
        }
        if($el -is [System.Windows.DependencyObject]){ foreach($c in [System.Windows.LogicalTreeHelper]::GetChildren($el)){ if($c -is [System.Windows.DependencyObject]){ $q.Enqueue($c) } } }
    }
}
# ---------------------------------------------------------------- keyboard for clickable cards (5.28.9)
# A few things you click are not buttons: the summary cards on What's on my PC and the sidebar's "still working" line
# (a Border or panel with a click handler). Marked Focusable with a hand cursor in the XAML, they are reached with Tab;
# Set-YumKeyboardClick makes Enter and Space do what a click does, by raising the same MouseLeftButtonUp event.
function Invoke-YumKeyboardClick {
    param($Sender,$KeyArgs)
    if($null -eq $Sender -or $null -eq $KeyArgs -or -not $Sender.IsKeyboardFocused){ return }
    if($KeyArgs.Key -ne [System.Windows.Input.Key]::Enter -and $KeyArgs.Key -ne [System.Windows.Input.Key]::Space){ return }
    $a=New-Object System.Windows.Input.MouseButtonEventArgs([System.Windows.Input.Mouse]::PrimaryDevice,[Environment]::TickCount,[System.Windows.Input.MouseButton]::Left)
    $a.RoutedEvent=[System.Windows.UIElement]::MouseLeftButtonUpEvent; $a.Source=$Sender
    $Sender.RaiseEvent($a); $KeyArgs.Handled=$true
}
function Set-YumKeyboardClick {
    # -Root and everything under it: a focusable element with a hand cursor that is not a control of its own.
    param($Root)
    if($null -eq $Root){ return }
    $q=New-Object System.Collections.Generic.Queue[object]; $q.Enqueue($Root)
    while($q.Count){
        $el=$q.Dequeue()
        if($el -is [System.Windows.FrameworkElement] -and $el -isnot [System.Windows.Controls.Control] -and $el.Focusable -and
           $null -ne $el.Cursor -and [string]$el.Cursor -eq 'Hand' -and $null -eq $el.Resources['YumKeyboardClick']){
            $el.Resources['YumKeyboardClick']=$true
            $el.Add_KeyDown({ param($s,$e) try{ Invoke-YumKeyboardClick -Sender $s -KeyArgs $e }catch{} })
        }
        if($el -is [System.Windows.DependencyObject]){ foreach($c in [System.Windows.LogicalTreeHelper]::GetChildren($el)){ if($c -is [System.Windows.DependencyObject]){ $q.Enqueue($c) } } }
    }
}
# ---------------------------------------------------------------- warning bar (5.28.8, group 7 spec 1b)
# One bar for every warning YUMRAM can fix (Style InfoBar in UI\Xaml\Theme.xaml): status icon, one sentence, the fix
# button on the right. In XAML:
#   <Border x:Name="MyBar" Style="{StaticResource InfoBar}" Tag="Look" Visibility="Collapsed"><DockPanel>
#     <Button x:Name="MyFix" DockPanel.Dock="Right" Margin="12,0,0,0" VerticalAlignment="Center" Style="{StaticResource GhostButton}"/>
#     <TextBlock Style="{StaticResource InfoBarIcon}"/><TextBlock Style="{StaticResource InfoBarText}"/>
#   </DockPanel></Border>
# then Set-YumInfoBar -Bar $ui.MyBar -Kind Look -Bold 'Ransomware guard is off.' -Text 'It stops ...' -ButtonText 'Turn on'
# when the problem is there and Hide-YumInfoBar -Bar $ui.MyBar once it is fixed. From code: New-YumInfoBar.
$script:YumInfoBarHeaders=@{}
function Get-YumInfoBarParts {
    # The bar's fix button (the first Button inside it) and its sentence (the TextBlock styled InfoBarText, else the
    # last TextBlock that is not the icon).
    param([Parameter(Mandatory=$true)][System.Windows.Controls.Border]$Bar)
    $btn=$null; $text=$null; $last=$null
    $iconStyle=$Bar.TryFindResource('InfoBarIcon'); $textStyle=$Bar.TryFindResource('InfoBarText')
    $q=New-Object System.Collections.Generic.Queue[object]; if($null -ne $Bar.Child){ $q.Enqueue($Bar.Child) }
    while($q.Count){
        $el=$q.Dequeue()
        if($el -is [System.Windows.Controls.Button]){ if($null -eq $btn){ $btn=$el }; continue }
        if($el -is [System.Windows.Controls.TextBlock]){
            if($null -ne $textStyle -and [object]::ReferenceEquals($el.Style,$textStyle)){ if($null -eq $text){ $text=$el } }
            elseif(-not ($null -ne $iconStyle -and [object]::ReferenceEquals($el.Style,$iconStyle))){ $last=$el }
            continue
        }
        foreach($c in [System.Windows.LogicalTreeHelper]::GetChildren($el)){ if($c -is [System.Windows.DependencyObject]){ $q.Enqueue($c) } }
    }
    if($null -eq $text){ $text=$last }
    return [pscustomobject]@{Button=$btn;Text=$text}
}
function Set-YumInfoBar {
    # Shows a warning bar. -Kind: Fix (red; its button is filled, PrimaryButton), Look (amber) or Info (blue) - those two
    # get an outlined button (GhostButton). -Bold is the sentence's bold first part, -Text the rest (Text colour, not the
    # status colour, so it reads on the tint). -ButtonText: a verb and its object, 1-3 words ("Turn on", "Restart now");
    # left out, the button keeps its text; -NoButton hides it. -HeaderButton: a filled button in the page header that
    # turns outlined while a Fix bar shows, so only one filled button is in view (Hide-YumInfoBar puts it back).
    param([Parameter(Mandatory=$true)][System.Windows.Controls.Border]$Bar,[ValidateSet('Fix','Look','Info')][string]$Kind='Info',[string]$Bold='',[string]$Text='',[string]$ButtonText='',[switch]$NoButton,[System.Windows.Controls.Button]$HeaderButton)
    $parts=Get-YumInfoBarParts -Bar $Bar
    $Bar.Tag=$Kind
    if($null -ne $parts.Text){
        $tb=$parts.Text; $tb.Inlines.Clear()
        if($Bold){ $r=New-Object System.Windows.Documents.Run($Bold.Trim()); $r.FontWeight=[System.Windows.FontWeights]::SemiBold; [void]$tb.Inlines.Add($r) }
        if($Text){ [void]$tb.Inlines.Add((New-Object System.Windows.Documents.Run($(if($Bold){' '+$Text.Trim()}else{$Text.Trim()})))) }
    }
    [System.Windows.Automation.AutomationProperties]::SetName($Bar,((@($Bold,$Text) | Where-Object { $_ }) -join ' '))
    if($null -ne $parts.Button){
        $b=$parts.Button
        if($ButtonText){ $b.Content=$ButtonText }
        $b.Visibility=$(if($NoButton -or -not [string]$b.Content){'Collapsed'}else{'Visible'})
        $st=$Bar.TryFindResource($(if($Kind -eq 'Fix'){'PrimaryButton'}else{'GhostButton'})); if($st -is [System.Windows.Style]){ $b.Style=$st }
    }
    if($Kind -eq 'Fix' -and $null -ne $HeaderButton){
        $primary=$Bar.TryFindResource('PrimaryButton'); $ghost=$Bar.TryFindResource('GhostButton')
        if(-not $script:YumInfoBarHeaders.ContainsKey($Bar) -and $null -ne $primary -and [object]::ReferenceEquals($HeaderButton.Style,$primary)){ $script:YumInfoBarHeaders[$Bar]=$HeaderButton; $HeaderButton.Style=$ghost }
    } else { Restore-YumInfoBarHeader -Bar $Bar }
    $Bar.Visibility='Visible'
}
function Restore-YumInfoBarHeader {
    # The header's filled button, outlined by Set-YumInfoBar while a Fix bar showed, is filled again.
    param([Parameter(Mandatory=$true)][System.Windows.Controls.Border]$Bar)
    if(-not $script:YumInfoBarHeaders.ContainsKey($Bar)){ return }
    $h=$script:YumInfoBarHeaders[$Bar]; $script:YumInfoBarHeaders.Remove($Bar)
    try{ $p=$Bar.TryFindResource('PrimaryButton'); if($p -is [System.Windows.Style]){ $h.Style=$p } }catch{}
}
function Hide-YumInfoBar {
    # The problem is fixed (or gone): the bar goes away by itself.
    param([System.Windows.Controls.Border]$Bar)
    if($null -eq $Bar){ return }
    $Bar.Visibility='Collapsed'
    Restore-YumInfoBarHeader -Bar $Bar
}
function New-YumInfoBar {
    # A warning bar built in code, for a place whose XAML has none. -Owner is any element in the window (its styles are
    # used); -OnClick runs when the fix button is pressed (the bar is in $this.Tag). Returns the bar, shown. Add it at the
    # top of its section (a StackPanel's Children.Insert(0, ...)), so it pushes the content down.
    param([System.Windows.FrameworkElement]$Owner,[ValidateSet('Fix','Look','Info')][string]$Kind='Info',[string]$Bold='',[string]$Text='',[string]$ButtonText='',[scriptblock]$OnClick)
    $find={ param([string]$k) $r=$null; if($null -ne $Owner){ $r=$Owner.TryFindResource($k) }; if($null -eq $r -and $null -ne [System.Windows.Application]::Current){ $r=[System.Windows.Application]::Current.TryFindResource($k) }; $r }
    $bar=New-Object System.Windows.Controls.Border; $bs=& $find 'InfoBar'; if($bs -is [System.Windows.Style]){ $bar.Style=$bs }
    $dp=New-Object System.Windows.Controls.DockPanel
    $btn=New-Object System.Windows.Controls.Button; [System.Windows.Controls.DockPanel]::SetDock($btn,[System.Windows.Controls.Dock]::Right); $btn.Margin='12,0,0,0'; $btn.VerticalAlignment='Center'; $btn.Tag=$bar
    if($null -ne $OnClick){ $btn.Add_Click($OnClick) }
    $icon=New-Object System.Windows.Controls.TextBlock; $is=& $find 'InfoBarIcon'; if($is -is [System.Windows.Style]){ $icon.Style=$is }
    $tb=New-Object System.Windows.Controls.TextBlock; $ts=& $find 'InfoBarText'; if($ts -is [System.Windows.Style]){ $tb.Style=$ts }else{ $tb.TextWrapping='Wrap' }
    [void]$dp.Children.Add($btn); [void]$dp.Children.Add($icon); [void]$dp.Children.Add($tb); $bar.Child=$dp
    if($null -ne $Owner){ foreach($k in 'PrimaryButton','GhostButton','InfoBarIcon','InfoBarText'){ $v=& $find $k; if($null -ne $v -and -not $bar.Resources.Contains($k)){ $bar.Resources[$k]=$v } } }
    Set-YumInfoBar -Bar $bar -Kind $Kind -Bold $Bold -Text $Text -ButtonText $ButtonText -NoButton:(-not $ButtonText)
    return $bar
}
function Set-YumFirstStepButton {
    # 5.28.8 (group 7, 1a): the first step on an empty page must be obvious - filled (PrimaryButton) while its list is
    # empty, outlined (GhostButton) once there is something in it ("Add a game...", "New profile").
    param([System.Windows.Controls.Button]$Button,[bool]$Empty)
    if($null -eq $Button){ return }
    $s=$Button.TryFindResource($(if($Empty){'PrimaryButton'}else{'GhostButton'})); if($s -is [System.Windows.Style]){ $Button.Style=$s }
}
function New-YumSafeConfirmWindow {
    # The question window for Confirm-YumSafeAction (UI\Xaml\ConfirmOption.xaml without its tick box): the safe answer
    # is the default button and has the focus, so Enter or Esc never goes ahead.
    param([string]$Title='YUMRAM',[string]$Heading,[string]$Message='',[string]$OkText='OK',[string]$CancelText='Cancel')
    [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\ConfirmOption.xaml')
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $w.Title=$Title; $w.FindName('Heading').Text=$Heading
    $m=$w.FindName('Message'); $m.Text=$Message; if(-not $Message){ $m.Visibility='Collapsed' }
    $w.FindName('OptionBox').Visibility='Collapsed'
    $i=$w.FindName('Icon'); $i.Text=[string][char]0xE7BA; try{ $i.Foreground=$w.FindResource('Warning') }catch{}
    $ok=$w.FindName('Ok'); $ok.Content=$OkText; $ok.IsDefault=$false; $ok.Tag=$w
    $ok.Add_Click({param($s,$e) $s.Tag.DialogResult=$true })
    $c=$w.FindName('Cancel'); $c.Content=$CancelText; $c.IsDefault=$true; $c.IsCancel=$true
    $w.Add_Loaded({param($s,$e) try{ [void]$s.FindName('Cancel').Focus() }catch{} })
    return $w
}
function Confirm-YumSafeAction {
    # Asks before something that interrupts work or cannot be undone (restart the PC, remove a browser extension).
    # Returns $true only when the go-ahead button was clicked; the safe answer is the default.
    param([string]$Title='YUMRAM',[string]$Heading,[string]$Message='',[string]$OkText='OK',[string]$CancelText='Cancel')
    try{
        $w=New-YumSafeConfirmWindow -Title $Title -Heading $Heading -Message $Message -OkText $OkText -CancelText $CancelText
        try{ $w.Owner=$script:Yum.Window }catch{}
        return [bool]$w.ShowDialog()
    }catch{
        try{ Write-YumLogException -Context 'Question window failed' -Exception $_.Exception }catch{}
        $a=[System.Windows.MessageBox]::Show(((@($Heading,$Message) | Where-Object { $_ }) -join "`n`n"),$Title,[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning,[System.Windows.MessageBoxResult]::No)
        return ($a -eq [System.Windows.MessageBoxResult]::Yes)
    }
}

# 5.28.8 (group 7, part 4): a failure says what happened in plain words and has a button - Try again or a fix, plus
# Copy details. Codes, paths and stack traces go to the log and to Copy details (for "Report a problem"), never on screen.
function Get-YumErrorDetails {
    # The technical text for a bug report: what YUMRAM was doing, its version, and every exception with its code
    # and where it happened. For Copy details only - never shown.
    param($ErrorInfo,[string]$Context='')
    $lines=New-Object System.Collections.Generic.List[string]
    $v=''; try{ $v=[string]$script:Yum.Config['Version'] }catch{}
    $lines.Add(('YUMRAM {0} - {1:yyyy-MM-dd HH:mm:ss}' -f $v,(Get-Date)))
    try{ $lines.Add(('Windows {0}' -f [Environment]::OSVersion.Version)) }catch{}
    if($Context){ $lines.Add($Context) }
    $ex=$null; $stack=''
    if($ErrorInfo -is [Management.Automation.ErrorRecord]){ $ex=$ErrorInfo.Exception; try{ $stack=[string]$ErrorInfo.ScriptStackTrace }catch{} }
    elseif($ErrorInfo -is [Exception]){ $ex=$ErrorInfo }
    elseif($null -ne $ErrorInfo){ $lines.Add([string]$ErrorInfo) }
    for($e=$ex; $null -ne $e; $e=$e.InnerException){ $lines.Add(('{0} (0x{1:X8}): {2}' -f $e.GetType().FullName,$e.HResult,$e.Message)) }
    if($stack){ $lines.Add($stack) }
    return ($lines.ToArray() -join "`r`n")
}

function Copy-YumDetails {
    # Puts the technical details on the clipboard for "Report a problem". Returns $true when it worked.
    param([string]$Text)
    if([string]::IsNullOrWhiteSpace($Text)){ return $false }
    try{ [System.Windows.Clipboard]::SetText($Text) }catch{ return $false }
    try{ Show-YumToast -Text 'Details copied. Paste them into Report a problem (About page).' }catch{}
    return $true
}

function New-YumProblemWindow {
    # The window for Show-YumProblem (UI\Xaml\ConfirmOption.xaml without its tick box): the sentence, [Try again] or
    # a fix as the main button, Copy details on the left, and Close (Enter / Esc) - closing never does anything.
    param([string]$Title='YUMRAM',[string]$Heading,[string]$Message='',[string]$ActionText='',[string]$Details='')
    [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\ConfirmOption.xaml')
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $w.Title=$Title; $w.FindName('Heading').Text=$Heading
    $m=$w.FindName('Message'); $m.Text=$Message; if(-not $Message){ $m.Visibility='Collapsed' }
    $w.FindName('OptionBox').Visibility='Collapsed'
    $i=$w.FindName('Icon'); $i.Text=[string][char]0xE7BA; try{ $i.Foreground=$w.FindResource('Warning') }catch{}
    $ok=$w.FindName('Ok'); $ok.IsDefault=$false; $ok.Tag=$w
    if($ActionText){ $ok.Content=$ActionText; $ok.Add_Click({param($s,$e) $s.Tag.DialogResult=$true }) } else { $ok.Visibility='Collapsed' }
    $c=$w.FindName('Cancel'); $c.Content='Close'; $c.IsDefault=$true; $c.IsCancel=$true
    $panel=$c.Parent
    if($Details -and $panel -is [System.Windows.Controls.Panel]){
        $copy=New-Object System.Windows.Controls.Button; $copy.Name='CopyDetails'; $copy.Content='Copy details'; $copy.Margin='0,0,8,0'; $copy.Tag=$Details
        $copy.ToolTip='Copies the technical details (for Report a problem). Nothing is sent.'
        try{ $copy.Style=$w.FindResource('QuietButton') }catch{ try{ $copy.Style=$w.FindResource('GhostButton') }catch{} }
        $copy.Add_Click({param($s,$e) [void](Copy-YumDetails -Text ([string]$s.Tag)) })
        $panel.Children.Insert(0,$copy); $w.RegisterName('CopyDetails',$copy)
    }
    $w.Add_Loaded({param($s,$e) try{ $b=$s.FindName('Ok'); if($b.Visibility -eq 'Visible'){ [void]$b.Focus() }else{ [void]$s.FindName('Cancel').Focus() } }catch{} })
    return $w
}

function Show-YumProblem {
    # Tells you something did not work: plain words, the button that helps (-ActionText / -OnAction, e.g. Try again)
    # and Copy details (the error, for Report a problem). Writes the details to the log too. Returns $true when the
    # action button was used (after -OnAction ran).
    # -ActionArgument is passed to -OnAction (a script block runs where Show-YumProblem runs, not where it was written).
    param([string]$Heading,[string]$Message='',$ErrorInfo=$null,[string]$Context='',[string]$ActionText='',[scriptblock]$OnAction=$null,$ActionArgument=$null,[string]$Title='YUMRAM')
    $details=''; if($null -ne $ErrorInfo -or $Context){ $details=Get-YumErrorDetails -ErrorInfo $ErrorInfo -Context $Context }
    try{ Write-YumLog ('{0} {1}' -f $Heading,($details -replace "`r`n",' | ')) }catch{}
    $go=$false
    try{
        $w=New-YumProblemWindow -Title $Title -Heading $Heading -Message $Message -ActionText $ActionText -Details $details
        try{ if($null -ne $script:Yum.Window -and $script:Yum.Window.IsVisible){ $w.Owner=$script:Yum.Window } }catch{}
        $go=[bool]$w.ShowDialog()
    }catch{
        try{ Write-YumLogException -Context 'Problem window failed' -Exception $_.Exception }catch{}
        try{ Show-YumToast -Text $Heading -Kind Warn }catch{}
    }
    if($go -and $null -ne $OnAction){ try{ & $OnAction $ActionArgument }catch{ try{ Write-YumLogException -Context ('{0} (after Try again)' -f $Heading) -Exception $_.Exception }catch{} } }
    return $go
}

function Show-YumOpenProblem {
    # 5.28.9 (TODO 174): the one message for every window or page that couldn't open: "<What> couldn't open. Nothing
    # was changed." with Try again (when -OnRetry is given) and Copy details. The whole error - type, code, message
    # and where it happened - goes to the log (Show-YumProblem); the error text itself is never part of what is shown.
    # -RetryArgument is passed to -OnRetry. Returns $true when Try again was used.
    param([Parameter(Mandatory)][string]$What,$ErrorInfo=$null,[string]$Context='',[scriptblock]$OnRetry=$null,$RetryArgument=$null)
    if(-not $Context){ $Context=$What }
    $retry=$(if($null -ne $OnRetry){'Try again'}else{''})
    return [bool](Show-YumProblem -Heading ('{0} couldn''t open.' -f $What) -Message 'Nothing was changed.' -ErrorInfo $ErrorInfo -Context $Context -ActionText $retry -OnAction $OnRetry -ActionArgument $RetryArgument)
}
function Enter-YumPage {
    # Called by a Show-* function instead of ShowDialog()/Show(). Returns $false when there is no shell
    # (tests, probes, or the main window is not up yet) so the caller falls back to a normal window.
    param([Parameter(Mandatory=$true)][string]$Key,[Parameter(Mandatory=$true)]$Window,[switch]$Persistent)
    try{ Set-YumPageEmptyListTexts -Key $Key -Window $Window }catch{}   # 5.28.4: also when shown as a window
    try{ Set-YumListFill -Root $Window }catch{}                         # 5.28.8 (group 8): lists use the room they have
    try{ Set-YumKeyboardClick -Root $Window }catch{}                    # 5.28.9: clickable cards work with Enter / Space too
    if(-not (Test-YumShellAvailable)){return $false}
    $content=$Window.Content
    $Window.Content=$null
    # Window-level resources (styles used only by this tool) travel with the content.
    try{
        if($null -ne $Window.Resources -and $Window.Resources.Count -gt 0 -and $content -is [System.Windows.FrameworkElement]){
            foreach($rk in @($Window.Resources.Keys)){ if(-not $content.Resources.Contains($rk)){ $content.Resources[$rk]=$Window.Resources[$rk] } }
        }
    }catch{}
    # 5.18.2: inside the main window the sidebar is how you leave a page, so the page's own Close / Done button
    # is hidden (on a persistent page it would also throw away the page and any work it is doing).
    try{ $cb=$Window.FindName('Close'); if($null -ne $cb){ $cb.Visibility=[System.Windows.Visibility]::Collapsed } }catch{}
    $entry=@{Key=$Key;Window=$Window;Content=$content;Persistent=[bool]$Persistent;Leaving=$false;Frame=$null}
    $script:Yum.Pages[$Key]=$entry
    $Window.Add_Closed({param($s,$e)
        try{
            foreach($k in @($script:Yum.Pages.Keys)){
                $p=$script:Yum.Pages[$k]
                if($null -eq $p -or -not [object]::ReferenceEquals($p.Window,$s)){continue}
                [void]$script:Yum.Pages.Remove($k)
                if($null -ne $p.Frame){ $p.Frame.Continue=$false }                       # Done/Close button on a blocking page
                elseif(-not $p.Leaving -and $script:Yum.CurrentPage -eq $k){ Open-YumPage -Key 'Overview' }  # Close on a persistent page
            }
        }catch{ Write-YumLogException -Context 'Hosted page close failed' -Exception $_.Exception }
    })
    Set-YumHostContent -Key $Key -Content $content
    if($Persistent){return $true}
    $frame=New-Object System.Windows.Threading.DispatcherFrame
    $entry.Frame=$frame
    $script:Yum.PageFrame=$frame
    try{ [System.Windows.Threading.Dispatcher]::PushFrame($frame) }
    finally{
        $script:Yum.PageFrame=$null
        $entry.Frame=$null
        $entry.Leaving=$true
        try{ if($script:Yum.Pages.ContainsKey($Key) -and [object]::ReferenceEquals($script:Yum.Pages[$Key],$entry)){ [void]$script:Yum.Pages.Remove($Key) } }catch{}
        try{ $Window.Close() }catch{}
    }
    # Opened directly (not from Open-YumPage's loop): nobody else will move on, so do it here.
    if([int]$script:Yum.NavLoopDepth -eq 0 -and $script:Yum.CurrentPage -eq $Key){
        $pending=[string]$script:Yum.PendingPage
        Set-YumHostContent -Key 'Overview' -Content $null
        if(-not [string]::IsNullOrWhiteSpace($pending)){ Open-YumPage -Key $pending }
    }
    return $true
}

function Invoke-YumPageFunction {
    param([string]$Key)
    switch($Key){
        'Health'{Show-YumHealth}
        'Processes'{Show-YumTopProcesses}
        'ReclaimCenter'{Show-YumMemoryReclaim}
        'Startup'{Show-YumStartupApps}
        'WindowsBloat'{Show-YumWindowsBloat}
        'DiskCleanup'{Show-YumDiskCleanup}
        'Uninstaller'{Show-YumUninstaller}
        'Security'{Show-YumSecurity}
        'Vpn'{Show-YumVpn}
        'Updates'{Show-YumUpdates}
        'Intelligence'{Show-YumIntelligence}
        'Diagnostics'{Show-YumDiagnostics}
        'Settings'{Show-YumSettings}
        'About'{Show-YumAbout}
    }
}

function Open-YumPage {
    param([Parameter(Mandatory=$true)][string]$Key)
    try{
        if(-not (Test-YumShellAvailable)){ if($Key -ne 'Overview'){Invoke-YumPageFunction -Key $Key}; return }
        if($Key -eq $script:Yum.CurrentPage){return}
        # A blocking page is on screen: ask it to finish; the loop below (further down the stack) opens $Key.
        if($null -ne $script:Yum.PageFrame){ $script:Yum.PendingPage=$Key; $script:Yum.PageFrame.Continue=$false; return }
        $next=$Key
        $script:Yum.NavLoopDepth=[int]$script:Yum.NavLoopDepth+1
        try{
        while(-not [string]::IsNullOrWhiteSpace($next)){
            $script:Yum.PendingPage=$null
            if($next -eq 'Overview'){ Set-YumHostContent -Key 'Overview' -Content $null; break }
            $cached=$script:Yum.Pages[$next]
            if($null -ne $cached -and [bool]$cached.Persistent){ Set-YumHostContent -Key $next -Content $cached.Content; try{ Invoke-YumPageRevisit -Key $next }catch{}; break }
            $isPersistent=($next -in $script:YumPersistentPages)
            Invoke-YumPageFunction -Key $next
            if($isPersistent){ break }
            # A blocking page just ended: go where the user asked, or back to Overview.
            $next=if(-not [string]::IsNullOrWhiteSpace([string]$script:Yum.PendingPage)){[string]$script:Yum.PendingPage}else{'Overview'}
            # If the page failed to host (error dialog) we are already back; stop instead of looping.
            if($next -eq 'Overview' -and $script:Yum.CurrentPage -eq 'Overview'){break}
        }
        } finally { $script:Yum.NavLoopDepth=[math]::Max(0,[int]$script:Yum.NavLoopDepth-1) }
    }catch{ Write-YumLogException -Context ("Open page '{0}' failed" -f $Key) -Exception $_.Exception; try{Set-YumHostContent -Key 'Overview' -Content $null}catch{} }
}

function Test-YumPageShowing {
    # True when a tool window is on screen, either as its own window or as the current page.
    param($Window)
    if($null -eq $Window){return $false}
    try{ if($Window.IsVisible){return $true} }catch{}
    try{
        $p=$script:Yum.Pages[[string]$script:Yum.CurrentPage]
        return ($null -ne $p -and [object]::ReferenceEquals($p.Window,$Window) -and $script:Yum.Window.IsVisible)
    }catch{ return $false }
}

function Test-YumPageAlive {
    # True when a tool window still exists (own window, or hosted page even if another page is in front).
    param($Window)
    if($null -eq $Window){return $false}
    try{ if($Window.IsVisible){return $true} }catch{}
    foreach($p in @($script:Yum.Pages.Values)){ if($null -ne $p -and [object]::ReferenceEquals($p.Window,$Window)){return $true} }
    return $false
}

function Test-YumSidebarShouldFold {
    # 5.28.8 (group 7, 2b): the sidebar shows icons only below 1100 px wide.
    param([double]$Width)
    return ($Width -gt 0 -and $Width -lt 1100)
}

function Get-YumOverviewLayout {
    # 5.28.8 (group 7, 2b): the Overview at a given window width: four cards in a row, or 2 x 2 below 1000 px; and the
    # smallest height of its scrolling part - the banners and cards as they are plus room for a usable graph (340 px).
    param([double]$WindowWidth,[double]$BannersHeight=0,[double]$CardsHeight=0)
    $two=($WindowWidth -gt 0 -and $WindowWidth -lt 1000)
    return [pscustomobject]@{Columns=$(if($two){2}else{4});Rows=$(if($two){2}else{1});MinHeight=[math]::Ceiling([math]::Max(0,$BannersHeight)+[math]::Max(0,$CardsHeight)+14+340)}
}

function Update-YumOverviewFit {
    # Applies Get-YumOverviewLayout to the Overview (cards grid and the scrolling body's smallest height).
    # -Window / -WindowWidth: PageLayoutTest lays the main window out offscreen at a given width.
    param($Window=$script:Yum.Window,[double]$WindowWidth=-1)
    $win=$Window; if($null -eq $win){ return }
    $cards=$win.FindName('OverviewCards'); $body=$win.FindName('OverviewBody'); $ban=$win.FindName('OverviewBanners')
    if($null -eq $cards -or $null -eq $body){ return }
    if($WindowWidth -lt 0){ $WindowWidth=$win.ActualWidth }
    $L=Get-YumOverviewLayout -WindowWidth $WindowWidth -BannersHeight $(if($null -ne $ban){$ban.ActualHeight}else{0}) -CardsHeight $cards.ActualHeight
    if($cards.Columns -ne $L.Columns){
        $cards.Columns=$L.Columns; $cards.Rows=$L.Rows
        $bottom=if($L.Rows -gt 1){12}else{0}
        foreach($c in @($cards.Children)){ try{ $m=$c.Margin; $c.Margin=New-Object System.Windows.Thickness($m.Left,$m.Top,$m.Right,$bottom) }catch{} }
        $cm=$cards.Margin; $cards.Margin=New-Object System.Windows.Thickness($cm.Left,$cm.Top,$cm.Right,$(if($L.Rows -gt 1){2}else{14}))
    }
    if([math]::Abs($body.MinHeight-$L.MinHeight) -ge 1){ $body.MinHeight=$L.MinHeight }
}

function Set-YumSidebarCompact {
    param([bool]$Compact)
    try{
        $ui=$script:Yum.Ui
        $script:Yum.SidebarCompact=$Compact
        $ui.Sidebar.Width=if($Compact){68}else{220}
        $vis=if($Compact){[System.Windows.Visibility]::Collapsed}else{[System.Windows.Visibility]::Visible}
        foreach($k in @('NavOverview','Health','Processes','ReclaimCenter','Startup','WindowsBloat','DiskCleanup','Uninstaller','Security','Vpn','Updates','Intelligence','Diagnostics','Settings','About')){
            $b=$ui[$k]; if($null -eq $b){continue}
            try{ $b.Content.Children[1].Visibility=$vis }catch{}
            $b.HorizontalContentAlignment=if($Compact){[System.Windows.HorizontalAlignment]::Center}else{[System.Windows.HorizontalAlignment]::Left}
            # 5.28.9: the narrow sidebar's page list has a scroll bar on a short window; less side padding keeps the 20 px icon whole.
            $b.Padding=if($Compact){New-Object System.Windows.Thickness(4,8,4,8)}else{New-Object System.Windows.Thickness(12,8,12,8)}
        }
        foreach($k in @('SideBrand','SideStatusPanel','NavHeadHome','NavHeadPerf','NavHeadStorage','NavHeadProtect','NavHeadKnow')){ if($null -ne $ui[$k]){ $ui[$k].Visibility=$vis } }
        $script:Yum['NavBadgeRefresh']=[datetime]::MinValue; try{ Update-YumNavBadges }catch{}
        if($null -ne $ui.SideRamCompact){ $ui.SideRamCompact.Visibility=if($Compact){[System.Windows.Visibility]::Visible}else{[System.Windows.Visibility]::Collapsed} }
    }catch{}
}

function Update-YumSideScanUi {
    # 5.15.2: shows a running Intelligence scan / research in the sidebar on every page (user report: the scan
    # was hard to notice). Reads the page's busy flags and, while researching, the small status file (1/s).
    try{
        $ui=$script:Yum.Ui;if($null -eq $ui['SideScanPanel']){return}
        $st=$null;try{ if(Test-YumPageAlive -Window $script:Yum.IntelligenceWindow){ $st=$script:Yum.IntelligenceWindow.Tag } }catch{}
        $scanning=($null -ne $st -and [bool]$st.Busy); $research=($null -ne $st -and [bool]$st.ResearchBusy)
        # 5.21.2 (user: "I don't want a double loading bar"): the sidebar line is for work on a page you are NOT
        # looking at - on the Intelligence page itself its own card shows the progress.
        if([string]$script:Yum.CurrentPage -eq 'Intelligence'){ $scanning=$false; $research=$false }
        if(-not $scanning -and -not $research){
            # 5.18.2: any other page still working out of sight (disk clean, uninstall, security check...).
            $o=$script:Yum['SideTaskOther']
            if($null -eq $o){ if($ui.SideScanPanel.Visibility -ne 'Collapsed'){$ui.SideScanPanel.Visibility='Collapsed'}; return }
            $script:Yum.SideTaskKey=[string]$o.Key
            $ui.SideScanPanel.Visibility='Visible'
            $ui.SideScanText.Text=(' {0}: {1}' -f $o.Title,$(if([string]$o.Text){[string]$o.Text}else{'working…'}))
            $ui.SideScanText.ToolTip=[string]$o.Text
            if($o.Percent -ge 0){ $ui.SideScanBar.IsIndeterminate=$false; $ui.SideScanBar.Value=$o.Percent }else{ $ui.SideScanBar.IsIndeterminate=$true }
            return
        }
        $script:Yum.SideTaskKey='Intelligence'
        if(((Get-Date)-[datetime]$script:Yum['LastSideScanRead']).TotalSeconds -lt 1){return}
        $script:Yum['LastSideScanRead']=Get-Date
        $ui.SideScanPanel.Visibility='Visible'
        if($scanning -and -not $research){ $ui.SideScanText.Text=' Identifying programs…'; $ui.SideScanBar.IsIndeterminate=$true; return }
        $s=$null;try{ $s=Get-Content -LiteralPath (Get-YumResearchStatusPath) -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }catch{}
        if($null -ne $s -and [int]$s.Total -gt 0){
            $ui.SideScanText.Text=(' Looking up online {0}/{1}: {2}' -f [int]$s.Index,[int]$s.Total,[string]$s.Name)
            $ui.SideScanBar.IsIndeterminate=$false; $ui.SideScanBar.Value=[math]::Min(100,[math]::Max(0,100.0*[int]$s.Index/[int]$s.Total))
        } else { $ui.SideScanText.Text=' Looking up online…'; $ui.SideScanBar.IsIndeterminate=$true }
    }catch{}
}
function Update-YumSidebarStatus {
    param([double]$UsedPercent,[double]$AvailableGB,[double]$TotalGB)
    try{
        $ui=$script:Yum.Ui
        if($null -ne $ui.SideRamText){ $ui.SideRamText.Text=('{0:N0}% used  •  {1:N1} GB free' -f $UsedPercent,$AvailableGB) }
        if($null -ne $ui.SideRamBar){ $ui.SideRamBar.Value=[math]::Min(100,[math]::Max(0,$UsedPercent)) }
        if($null -ne $ui.SideRamCompact){ $ui.SideRamCompact.Text=('{0:N0}%' -f $UsedPercent) }
        if($null -ne $ui.SideRamBar){ $ui.SideRamBar.Foreground=if($UsedPercent -ge 85){Get-YumBrush '#F87171'}elseif($UsedPercent -ge 70){Get-YumBrush '#FBBF24'}else{Get-YumBrush '#CFA8FF'} }
    }catch{}
}

function Initialize-YumShell {
    $ui=$script:Yum.Ui
    $script:Yum.Pages=@{}
    $script:Yum.CurrentPage='Overview'
    $script:Yum.PageFrame=$null
    $script:Yum.PendingPage=$null
    $script:Yum.NavLoopDepth=0
    $ui.NavOverview.Add_Click({Open-YumPage -Key 'Overview'})
    try{ $ui.Health.Add_Click({Open-YumPage -Key 'Health'}) }catch{}
    $ui.Processes.Add_Click({Open-YumPage -Key 'Processes'})
    $ui.ReclaimCenter.Add_Click({Open-YumPage -Key 'ReclaimCenter'})
    $ui.Startup.Add_Click({Open-YumPage -Key 'Startup'})
    try{ $ui.WindowsBloat.Add_Click({Open-YumPage -Key 'WindowsBloat'}) }catch{}
    try{ $ui.DiskCleanup.Add_Click({Open-YumPage -Key 'DiskCleanup'}) }catch{}
    try{ $ui.Uninstaller.Add_Click({Open-YumPage -Key 'Uninstaller'}) }catch{}
    try{ $ui.Security.Add_Click({Open-YumPage -Key 'Security'}) }catch{}
    try{ $ui.Vpn.Add_Click({Open-YumPage -Key 'Vpn'}) }catch{}
    try{ $ui.Updates.Add_Click({Open-YumPage -Key 'Updates'}) }catch{}
    $ui.Intelligence.Add_Click({Open-YumPage -Key 'Intelligence'})
    try{ $ui.Diagnostics.Add_Click({Open-YumPage -Key 'Diagnostics'}) }catch{}
    $ui.Settings.Add_Click({Open-YumPage -Key 'Settings'})
    $ui.About.Add_Click({Open-YumPage -Key 'About'})
    $ui.SidebarToggle.Add_Click({Set-YumSidebarCompact -Compact (-not [bool]$script:Yum.SidebarCompact);$script:Yum.SidebarPinnedByUser=$true})
    # Keyboard: Ctrl+1..7 jump to a page (accessibility; works from anywhere in the window).
    $script:Yum.Window.Add_PreviewKeyDown({param($s,$e)
        try{
            if(([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -eq 0){return}
            $map=@{D1='Overview';D2='Processes';D3='ReclaimCenter';D4='Startup';D5='Intelligence';D6='Settings';D7='About';D8='WindowsBloat';NumPad8='WindowsBloat';D9='DiskCleanup';NumPad9='DiskCleanup';D0='Uninstaller';NumPad0='Uninstaller';NumPad1='Overview';NumPad2='Processes';NumPad3='ReclaimCenter';NumPad4='Startup';NumPad5='Intelligence';NumPad6='Settings';NumPad7='About'}
            $k=[string]$e.Key
            if($map.ContainsKey($k)){ $e.Handled=$true; Open-YumPage -Key $map[$k] }
        }catch{}
    })
    # Adaptive sidebar: icons only when the window is narrow (NavigationView LeftCompact behaviour).
    # 5.28.8 (group 7, 2b): icons only below 1100 px (a 1280 px wide window keeps its labels); the Overview's four cards
    # go 2 x 2 below 1000 px.
    $script:Yum.Window.Add_SizeChanged({param($s,$e)
        try{ if(-not [bool]$script:Yum.SidebarPinnedByUser){ $want=(Test-YumSidebarShouldFold -Width $s.ActualWidth); if($want -ne [bool]$script:Yum.SidebarCompact){Set-YumSidebarCompact -Compact $want} } }catch{}
        try{ Update-YumOverviewFit }catch{}
    })
    foreach($n in 'OverviewBanners','OverviewCards'){ try{ $el=$script:Yum.Window.FindName($n); if($null -ne $el){ $el.Add_SizeChanged({ try{ Update-YumOverviewFit }catch{} }) } }catch{} }
    # 5.28.8 (group 7, 2b): first open 1280 x 800, never more than 90 % of the screen, centred (Set-YumWindowFit).
    try{ Set-YumWindowFit -Window $script:Yum.Window -Center }catch{}
    Set-YumSidebarCompact -Compact $false
    Update-YumNavSelection -Key 'Overview'
    # 5.18.2: busy bar / sidebar dots follow page work quickly (cheap: reads a few flags).
    try{
        $bt=New-Object System.Windows.Threading.DispatcherTimer; $bt.Interval=[TimeSpan]::FromMilliseconds(400)
        $bt.Add_Tick({ try{ if($script:Yum.Window.IsVisible){ Update-YumPageBusyUi; Update-YumSideScanUi; Update-YumNavBadges } }catch{} })
        $script:Yum.BusyTimer=$bt; $bt.Start()
    }catch{}
}

# ---------------------------------------------------------------- global hotkey (Mem Reduct parity)
if(-not ('YumRamHotkey' -as [type])){
    Add-YumCompiledType -TypeName 'YumRamHotkey' -ReferencedAssemblies PresentationCore,WindowsBase,PresentationFramework -Source @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;
public class YumRamHotkey : IDisposable {
    [DllImport("user32.dll", SetLastError=true)] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll", SetLastError=true)] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    private HwndSource _source; private IntPtr _hwnd; private int _id;
    public bool Registered; public int LastError;
    public event EventHandler Pressed;
    public YumRamHotkey(IntPtr hwnd, int id, uint modifiers, uint vk) {
        _hwnd = hwnd; _id = id;
        _source = HwndSource.FromHwnd(hwnd);
        if (_source != null) { _source.AddHook(Hook); }
        Registered = RegisterHotKey(hwnd, id, modifiers | 0x4000u, vk); // MOD_NOREPEAT
        if (!Registered) { LastError = Marshal.GetLastWin32Error(); }
    }
    private IntPtr Hook(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) {
        if (msg == 0x0312 && wParam.ToInt32() == _id) { handled = true; EventHandler h = Pressed; if (h != null) { h(this, EventArgs.Empty); } }
        return IntPtr.Zero;
    }
    public void Dispose() {
        try { if (Registered) { UnregisterHotKey(_hwnd, _id); } } catch { }
        Registered = false;
        try { if (_source != null) { _source.RemoveHook(Hook); } } catch { }
    }
}
'@
}

function ConvertFrom-YumHotkeyText {
    # "Ctrl+Alt+R" -> @{Modifiers=uint;Key=uint;Text='Ctrl+Alt+R'}; $null when invalid.
    param([string]$Text)
    if([string]::IsNullOrWhiteSpace($Text)){return $null}
    $mods=[uint32]0;$vk=[uint32]0;$parts=@()
    foreach($raw in ($Text -split '\+')){
        $p=$raw.Trim(); if(-not $p){continue}
        switch -Regex ($p){
            '^(ctrl|control)$'{$mods=$mods -bor 0x2;$parts+='Ctrl';continue}
            '^alt$'{$mods=$mods -bor 0x1;$parts+='Alt';continue}
            '^shift$'{$mods=$mods -bor 0x4;$parts+='Shift';continue}
            '^(win|windows)$'{$mods=$mods -bor 0x8;$parts+='Win';continue}
            default{
                $name=if($p -match '^\d$'){'D'+$p}else{$p}
                if($name -notmatch '^[A-Za-z][A-Za-z0-9]*$'){return $null}
                $key=[System.Windows.Input.Key]::None
                try{ $key=[System.Windows.Input.Key][Enum]::Parse([System.Windows.Input.Key],$name,$true) }catch{ return $null }
                if($key -eq [System.Windows.Input.Key]::None){return $null}
                if($vk -ne 0){return $null}
                $vk=[uint32][System.Windows.Input.KeyInterop]::VirtualKeyFromKey($key)
                $parts+=($p.Substring(0,1).ToUpperInvariant()+$p.Substring(1))
            }
        }
    }
    if($vk -eq 0 -or $mods -eq 0){return $null}   # a bare key would steal normal typing
    return [pscustomobject]@{Modifiers=$mods;Key=$vk;Text=($parts -join '+')}
}

function Register-YumGlobalHotkey {
    # 5.21.2: the Overview shows the shortcut only when it works; a problem (key taken by another program) is shown in Settings.
    try{
        if($null -ne $script:Yum.Hotkey){ try{$script:Yum.Hotkey.Dispose()}catch{}; $script:Yum.Hotkey=$null }
        $script:Yum.HotkeyStatus='Off'
        if(-not [bool]$script:Yum.Config['GlobalHotkeyEnabled']){return}
        $spec=ConvertFrom-YumHotkeyText -Text ([string]$script:Yum.Config['GlobalHotkey'])
        if($null -eq $spec){ $script:Yum.HotkeyStatus='Invalid shortcut'; Write-YumLog ('Global hotkey "{0}" is not valid; use e.g. Ctrl+Alt+R.' -f [string]$script:Yum.Config['GlobalHotkey']); return }
        $hwnd=(New-Object System.Windows.Interop.WindowInteropHelper($script:Yum.Window)).EnsureHandle()
        $hk=New-Object YumRamHotkey($hwnd,0x5952,$spec.Modifiers,$spec.Key)
        # 5.23.0 (user: "don't work around problems, solve them"): when the chosen shortcut is taken by another program,
        # use the first free alternative instead of leaving Free RAM without a shortcut - and say which one.
        $wanted=$spec.Text
        if(-not $hk.Registered){
            foreach($alt in 'Ctrl+Alt+Shift+R','Ctrl+Alt+F10','Ctrl+Shift+F10'){
                if($alt -eq $wanted){ continue }
                $s2=ConvertFrom-YumHotkeyText -Text $alt; if($null -eq $s2){ continue }
                $h2=New-Object YumRamHotkey($hwnd,0x5952,$s2.Modifiers,$s2.Key)
                if($h2.Registered){ $hk.Dispose(); $hk=$h2; $spec=$s2; Write-YumLog ('Global hotkey {0} is taken by another program; using {1} instead.' -f $wanted,$alt); break }
                $h2.Dispose()
            }
        }
        if(-not $hk.Registered){ $hk.Dispose(); $script:Yum.HotkeyStatus=('{0} is used by another program' -f $spec.Text); Write-YumLog ('Global hotkey {0} could not be registered (Win32 error {1}); another program probably owns it.' -f $spec.Text,$hk.LastError); return }
        $hk.Add_Pressed({
            try{
                if(Request-YumMemoryReclaim -Mode Quick){
                    $script:Yum.TrayReclaimPending=$true
                    Set-YumFooter (' Freeing RAM (hotkey {0})…' -f [string]$script:Yum.HotkeyText)
                    try{ if($null -ne $script:Yum.Ui.ReclaimStatus){$script:Yum.Ui.ReclaimStatus.Text='Freeing RAM… results appear in a few seconds.'} }catch{}
                    if(-not $script:Yum.Window.IsVisible){ Show-YumTrayNotice -Title 'YUMRAM' -Text 'Freeing RAM…' }
                }
            }catch{ Write-YumLogException -Context 'Hotkey Free RAM failed' -Exception $_.Exception }
        })
        $script:Yum.Hotkey=$hk
        $script:Yum.HotkeyText=$spec.Text
        $script:Yum.HotkeyStatus=if($spec.Text -ne $wanted){'{0} frees RAM from anywhere ({1} is taken by another program)' -f $spec.Text,$wanted}else{'{0} frees RAM from anywhere' -f $spec.Text}
        Write-YumLog ('Global hotkey registered: {0} = Free RAM now.' -f $spec.Text)
    }catch{ $script:Yum.HotkeyStatus='Unavailable'; Write-YumLogException -Context 'Global hotkey registration failed' -Exception $_.Exception }
    finally{ try{ if($null -ne $script:Yum.Ui -and $null -ne $script:Yum.Ui['HotkeyHint']){ $script:Yum.Ui.HotkeyHint.Text=if($null -ne $script:Yum.Hotkey -and [bool]$script:Yum.Hotkey.Registered){' '+[string]$script:Yum.HotkeyStatus}else{''} } }catch{} }
}

# ---------------------------------------------------------------- freed-RAM statistics (IObit / Wise parity)
function Get-YumStatsPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'stats.json') }

function Get-YumFreedStats {
    if($null -ne $script:Yum.FreedStats){ return $script:Yum.FreedStats }
    $s=[ordered]@{Day=(Get-Date).ToString('yyyy-MM-dd');TodayGB=0.0;TodayRuns=0;TotalGB=0.0;TotalRuns=0;BestGB=0.0;Since=(Get-Date).ToString('yyyy-MM-dd')}
    try{
        $p=Get-YumStatsPath
        if(Test-Path -LiteralPath $p){
            $j=Get-Content -LiteralPath $p -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            foreach($k in @($s.Keys)){ if($null -ne $j.PSObject.Properties[$k]){ $s[$k]=$j.$k } }
        }
    }catch{}
    $script:Yum.FreedStats=$s
    return $s
}

function Add-YumFreedStat {
    # Counts Available RAM actually gained (measured after Windows settles), never trimmed working set.
    param([double]$GainGB,[string]$Source='',[switch]$SameReclaim)
    try{
        if($GainGB -le 0.01){return}
        $s=Get-YumFreedStats
        $today=(Get-Date).ToString('yyyy-MM-dd')
        if([string]$s.Day -ne $today){$s.Day=$today;$s.TodayGB=0.0;$s.TodayRuns=0}
        $s.TodayGB=[math]::Round([double]$s.TodayGB+$GainGB,3);if(-not $SameReclaim){$s.TodayRuns=[int]$s.TodayRuns+1}
        $s.TotalGB=[math]::Round([double]$s.TotalGB+$GainGB,3);if(-not $SameReclaim){$s.TotalRuns=[int]$s.TotalRuns+1}
        if($GainGB -gt [double]$s.BestGB){$s.BestGB=[math]::Round($GainGB,3)}
        try{ ([pscustomobject]$s | ConvertTo-Json) | Set-Content -LiteralPath (Get-YumStatsPath) -Encoding UTF8 }catch{}
        Update-YumFreedStatsUi
    }catch{}
}

function Update-YumFreedStatsUi {
    try{
        $ui=$script:Yum.Ui; if($null -eq $ui -or $null -eq $ui['FreedToday']){return}
        $s=Get-YumFreedStats
        $today=(Get-Date).ToString('yyyy-MM-dd')
        $tGB=if([string]$s.Day -eq $today){[double]$s.TodayGB}else{0.0}
        $tRuns=if([string]$s.Day -eq $today){[int]$s.TodayRuns}else{0}
        $ui.FreedToday.Text=('{0:N1} GB' -f $tGB)
        $ui.FreedTodayRuns.Text=if($tRuns -eq 1){'1 reclaim today'}else{'{0} reclaims today' -f $tRuns}
        $ui.FreedTotal.Text=('{0:N1} GB' -f [double]$s.TotalGB)
        $ui.FreedTotalRuns.Text=('{0:N0} {1} since {2}' -f [int]$s.TotalRuns,$(if([int]$s.TotalRuns -eq 1){'reclaim'}else{'reclaims'}),[string]$s.Since)
    }catch{}
}
