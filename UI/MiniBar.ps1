#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15.2 (user request: "minimize to a little bar or box that can float and move on screen, and be able to hide it
# in the tray / the little arrow on the taskbar"). A small always-on-top bar with RAM, CPU, GPU and disk, Free RAM,
# Open and Hide (to the tray icon). Drag it anywhere; its position is remembered. Reads only while it is visible
# (every 2 s, ~20-40 ms measured for all four readings).

$script:YumMiniXaml=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM mini" UseLayoutRounding="True" WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        Topmost="True" ShowInTaskbar="False" SizeToContent="WidthAndHeight" ShowActivated="False">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#F4EEFB"/><Setter Property="Background" Value="#2A1C3A"/><Setter Property="BorderBrush" Value="#4C3470"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontFamily" Value="Segoe UI Variable Text, Segoe UI"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2E2040"/><Setter TargetName="Bd" Property="BorderBrush" Value="#A855F7"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Border x:Name="Shell" Background="#F01A1024" BorderBrush="#4C3470" BorderThickness="1" CornerRadius="8" Padding="10,7" Cursor="SizeAll"
          ToolTip="YUMRAM mini bar. Drag to move, double-click to open YUMRAM, right-click to choose what it shows.">
    <StackPanel Orientation="Horizontal">
      <TextBlock Text="YUM" FontWeight="SemiBold" Foreground="#D8B4FE" VerticalAlignment="Center" Margin="0,0,10,0" FontSize="12"/>
      <StackPanel x:Name="Stats" Orientation="Horizontal" VerticalAlignment="Center"/>
      <StackPanel x:Name="Buttons" Orientation="Horizontal" VerticalAlignment="Center">
      <Button x:Name="MiniFree" Content="Free RAM" Margin="10,0,0,0" Padding="9,3" FontSize="12" Cursor="Hand" ToolTip="Free RAM now (same as the main button)"/>
      <Button x:Name="MiniOpen" Content="Open" Margin="6,0,0,0" Padding="9,3" FontSize="12" Cursor="Hand" ToolTip="Open the full YUMRAM window"/>
      <Button x:Name="MiniHide" Content="–" AutomationProperties.Name="Hide the mini bar" Margin="6,0,0,0" Padding="8,1" FontSize="13" FontWeight="Bold" Cursor="Hand" ToolTip="Hide to the YUMRAM icon near the clock (it may be under the ^ arrow). Click the icon to bring YUMRAM back."/>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
'@

function New-YumMiniStat {
    param([string]$Label,[string]$Hex)
    $sp=New-Object System.Windows.Controls.StackPanel; $sp.Margin='0,0,12,0'; $sp.VerticalAlignment='Center'
    $top=New-Object System.Windows.Controls.TextBlock; $top.FontSize=12; $top.Foreground=Get-YumBrush '#F4EEFB'   # 5.27.7: the theme's text colour (the pale tint vanished on light themes)
    $r1=New-Object System.Windows.Documents.Run ($Label+' '); $r1.Foreground=Get-YumBrush '#B9A9CB'
    $r2=New-Object System.Windows.Documents.Run '--'; $r2.FontWeight='SemiBold'
    [void]$top.Inlines.Add($r1); [void]$top.Inlines.Add($r2)
    $bar=New-Object System.Windows.Controls.ProgressBar; $bar.Height=3; $bar.Width=54; $bar.Minimum=0; $bar.Maximum=100; $bar.Margin='0,2,0,0'
    $bar.Foreground=Get-YumBrush $Hex; $bar.Background=Get-YumBrush '#33244A'; $bar.BorderThickness='0'
    [void]$sp.Children.Add($top); [void]$sp.Children.Add($bar)
    return [pscustomobject]@{Panel=$sp;Value=$r2;Bar=$bar;Hex=$Hex}
}

# 5.28.6 (GitHub #40): the remembered spot was checked against the main screen only, so a mini bar on a second monitor
# jumped back to the main screen at every start. Every screen's work area counts now.
function Get-YumScreenWorkAreas {
    # Each screen's work area (without the taskbar) in WPF units; the main screen's alone if the screens can't be read.
    $out=@()
    try{
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $px=[double][System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width; $dip=[double][System.Windows.SystemParameters]::PrimaryScreenWidth
        $k=if($px -gt 0 -and $dip -gt 0){ $dip/$px }else{ 1.0 }   # pixels -> WPF units (display scaling)
        foreach($s in [System.Windows.Forms.Screen]::AllScreens){ $a=$s.WorkingArea; $out+=[pscustomobject]@{Left=$a.Left*$k;Top=$a.Top*$k;Right=$a.Right*$k;Bottom=$a.Bottom*$k} }
    }catch{}
    if(-not $out.Count){ $wa=[System.Windows.SystemParameters]::WorkArea; $out+=[pscustomobject]@{Left=$wa.Left;Top=$wa.Top;Right=$wa.Right;Bottom=$wa.Bottom} }
    return ,$out
}
function Test-YumMiniBarSpot {
    # True when a remembered position is on one of the screens (enough of the bar shows to grab it).
    param([double]$Left,[double]$Top,[object[]]$Areas)
    foreach($a in @($Areas)){ if($null -eq $a){ continue }; if($Left -ge [double]$a.Left -and $Left -lt ([double]$a.Right-60) -and $Top -ge [double]$a.Top -and $Top -lt ([double]$a.Bottom-30)){ return $true } }
    return $false
}

function Initialize-YumMiniBar {
    if($null -ne $script:Yum['MiniBar']){return $script:Yum['MiniBar']}
    $x=$script:YumMiniXaml; try{ $x=Convert-YumThemeText $x }catch{}   # 5.27.4: the mini bar follows the theme too
    $w=[Windows.Markup.XamlReader]::Parse($x)
    $stats=$w.FindName('Stats')
    $m=@{Window=$w;Ram=(New-YumMiniStat 'RAM' '#CFA8FF');Cpu=(New-YumMiniStat 'CPU' '#FF9ECD');Gpu=(New-YumMiniStat 'GPU' '#B7E3FF');Disk=(New-YumMiniStat 'Disk' '#7DD3FC');Net=(New-YumMiniStat 'Net' '#86EFAC')}
    foreach($k in 'Ram','Cpu','Gpu','Disk','Net'){ [void]$stats.Children.Add($m[$k].Panel) }
    $m.Net.Bar.Visibility='Collapsed'; $m.Net.Panel.ToolTip='Network: download / upload speed right now (all adapters)'   # 5.15.5
    # Position: remembered, else bottom-right above the taskbar. Kept on screen if the display changed.
    $wa=[System.Windows.SystemParameters]::WorkArea
    $left=$null;$top=$null; try{ $left=$script:Yum.Config['MiniBarLeft'];$top=$script:Yum.Config['MiniBarTop'] }catch{}
    $w.WindowStartupLocation='Manual'
    if($null -ne $left -and $null -ne $top -and (Test-YumMiniBarSpot -Left ([double]$left) -Top ([double]$top) -Areas (Get-YumScreenWorkAreas))){ $w.Left=[double]$left; $w.Top=[double]$top }
    else { $w.Left=$wa.Right-560; $w.Top=$wa.Bottom-70 }
    $w.FindName('Shell').Add_MouseLeftButtonDown({ param($s,$e)
        try{ if($e.ClickCount -ge 2){ Show-YumFromMiniBar; return }; if([bool]$script:Yum.Config['MiniBarLocked']){ return }; $script:Yum['MiniBar'].Window.DragMove()
             Update-YumConfigValue -Name MiniBarLeft -Value ([math]::Round($script:Yum['MiniBar'].Window.Left)); Update-YumConfigValue -Name MiniBarTop -Value ([math]::Round($script:Yum['MiniBar'].Window.Top)) }catch{} })
    $w.FindName('MiniFree').Add_Click({ try{ if(Request-YumMemoryReclaim -Mode Quick){ $script:Yum.TrayReclaimPending=$true; $script:Yum['MiniBar'].Window.FindName('MiniFree').Content='Freeing…' } }catch{ Write-YumLogException -Context 'Mini bar Free RAM failed' -Exception $_.Exception } })
    $w.FindName('MiniOpen').Add_Click({ Show-YumFromMiniBar })
    $hide=$w.FindName('MiniHide')
    $hide.Add_Click({ try{ if($null -ne $script:Yum.TrayIcon){ $script:Yum['MiniBar'].Window.Hide(); Show-YumTrayNotice -Title 'YUMRAM is still running' -Text 'Click the YUMRAM icon near the clock (it may be under the ^ arrow) to bring it back.' } }catch{} })
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(2)
    $t.Add_Tick({ Update-YumMiniBar })
    $m.Timer=$t
    $w.Add_IsVisibleChanged({ try{ $mb=$script:Yum['MiniBar']; if($mb.Window.IsVisible){ Update-YumMiniBar; $mb.Timer.Start() }else{ $mb.Timer.Stop() } }catch{} })
    $script:Yum['MiniBar']=$m
    try{ $w.FindName('Shell').ContextMenu=(New-YumMiniBarMenu) }catch{}
    Set-YumMiniBarLayout
    return $m
}

function Set-YumMiniStat {
    param($Stat,[double]$Percent,[string]$Text,[double]$Warn=70,[double]$Danger=90)
    $Stat.Value.Text=$Text; $Stat.Bar.Value=[math]::Min(100,[math]::Max(0,$Percent))
    $Stat.Bar.Foreground=Get-YumBrush $(if($Percent -ge $Danger){'#F87171'}elseif($Percent -ge $Warn){'#FBBF24'}else{$Stat.Hex})
}

function Update-YumMiniBar {
    $mb=$script:Yum['MiniBar']; if($null -eq $mb -or -not $mb.Window.IsVisible){return}
    try{
        $m=Get-YumMemoryTelemetry
        if($null -ne $m){ Set-YumMiniStat $mb.Ram ([double]$m.UsedPercent) ('{0:N0}%' -f [double]$m.UsedPercent) 70 85; $mb.Ram.Panel.ToolTip=('{0:N1} GB free for programs' -f [double]$m.AvailableGB) }
        $c=Get-YumLiveReading -Kind Cpu; if($null -ne $c){ Set-YumMiniStat $mb.Cpu ([double]$c.Percent) ('{0:N0}%' -f [double]$c.Percent) }
        $g=Get-YumLiveReading -Kind Gpu; if($null -ne $g){ Set-YumMiniStat $mb.Gpu ([double]$g.Busiest) ('{0:N0}%' -f [double]$g.Busiest) 70 95 }
        $n=Get-YumLiveNetwork; if($null -ne $n){ $mb.Net.Value.Text=('{0} {1}' -f (Format-YumNetSpeed $n.Down),(Format-YumNetSpeed $n.Up)) } else { $mb.Net.Value.Text='…' }
        $d=Get-YumLiveReading -Kind Disk; if($null -ne $d -and $null -ne $d.Busiest){ Set-YumMiniStat $mb.Disk ([double]$d.Busiest) ('{0:N0}%' -f [double]$d.Busiest) 60 90 }
        $mb.Window.FindName('MiniHide').IsEnabled=($null -ne $script:Yum.TrayIcon)
        $free=$mb.Window.FindName('MiniFree'); if([string]$free.Content -ne 'Free RAM' -and -not (Test-YumReclaimBusy)){ $free.Content='Free RAM' }
    }catch{}
}

function Show-YumMiniBar {
    # Main window out of the way, mini bar on screen.
    try{
        $mb=Initialize-YumMiniBar
        if($null -ne $script:Yum.Window -and $script:Yum.Window.IsVisible){ $script:Yum.Window.Hide() }
        $mb.Window.Show()
        Write-YumLog 'Mini bar shown.'
    }catch{ Write-YumLogException -Context 'Mini bar failed; using the tray instead' -Exception $_.Exception; try{ Hide-YumToTray }catch{} }
}

function Hide-YumMiniBar { try{ $mb=$script:Yum['MiniBar']; if($null -ne $mb){ $mb.Window.Hide() } }catch{} }

function Show-YumFromMiniBar { Hide-YumMiniBar; Show-YumMainWindow }

function Test-YumMiniBarPreferred { try{ return [bool]$script:Yum.Config['MiniBarOnMinimize'] }catch{ return $false } }

function Close-YumMiniBar {
    try{ $mb=$script:Yum['MiniBar']; if($null -ne $mb){ $mb.Timer.Stop(); $mb.Window.Close(); $script:Yum['MiniBar']=$null } }catch{}
}

# 5.21.2 (user: "better mini bar"; TrafficMonitor-style): right-click to choose what it shows, hide the buttons for a
# compact bar, lock it in place and make it see-through. Remembered in the settings.
$script:YumMiniItems=@(@('Ram','RAM'),@('Cpu','CPU'),@('Gpu','Graphics (GPU)'),@('Disk','Disk'),@('Net','Network speed'))

function Get-YumMiniBarItems {
    $v=[string]$script:Yum.Config['MiniBarItems']
    if(-not $v){ return @('Ram','Cpu','Gpu','Disk','Net') }
    return @($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -in 'Ram','Cpu','Gpu','Disk','Net' })
}

function Set-YumMiniBarLayout {
    $mb=$script:Yum['MiniBar']; if($null -eq $mb){ return }
    $on=@(Get-YumMiniBarItems)
    foreach($k in 'Ram','Cpu','Gpu','Disk','Net'){ $mb[$k].Panel.Visibility=$(if($on -contains $k){'Visible'}else{'Collapsed'}) }
    $btn=($script:Yum.Config['MiniBarButtons'] -ne $false)
    $mb.Window.FindName('Buttons').Visibility=$(if($btn){'Visible'}else{'Collapsed'})
    $op=0.97; try{ if($null -ne $script:Yum.Config['MiniBarOpacity']){ $op=[math]::Min(1.0,[math]::Max(0.4,[double]$script:Yum.Config['MiniBarOpacity'])) } }catch{}
    # 5.27.7 (user: "some are hard to read"): see-through fades only the background - text and numbers stay solid.
    $mb.Window.Opacity=1.0
    try{ $sh=$mb.Window.FindName('Shell'); $c=(Get-YumBrush '#1A1024').Color; $sh.Background=New-Object System.Windows.Media.SolidColorBrush([System.Windows.Media.Color]::FromArgb([byte][math]::Round(255*$op),$c.R,$c.G,$c.B)) }catch{}
    $mb.Window.FindName('Shell').Cursor=$(if([bool]$script:Yum.Config['MiniBarLocked']){'Arrow'}else{'SizeAll'})
}

function New-YumMiniBarMenu {
    $cm=New-Object System.Windows.Controls.ContextMenu
    $cm.Add_Opened({ param($s,$e) try{ foreach($it in $s.Items){ if($it -is [System.Windows.Controls.MenuItem] -and $it.Tag -is [string]){
        $tg=[string]$it.Tag
        if($tg -like 'item:*'){ $it.IsChecked=(@(Get-YumMiniBarItems) -contains $tg.Substring(5)) }
        elseif($tg -eq 'buttons'){ $it.IsChecked=($script:Yum.Config['MiniBarButtons'] -ne $false) }
        elseif($tg -eq 'lock'){ $it.IsChecked=[bool]$script:Yum.Config['MiniBarLocked'] }
        elseif($tg -like 'op:*'){ $cur=0.97; try{ if($null -ne $script:Yum.Config['MiniBarOpacity']){ $cur=[double]$script:Yum.Config['MiniBarOpacity'] } }catch{}; $it.IsChecked=([math]::Abs($cur-[double]$tg.Substring(3)) -lt 0.02) } } } }catch{} })
    $add={ param([string]$Header,[string]$Tag,[bool]$Checkable) $mi=New-Object System.Windows.Controls.MenuItem; $mi.Header=$Header; $mi.Tag=$Tag; $mi.IsCheckable=$Checkable; $mi.Add_Click({ param($s,$e) try{ Invoke-YumMiniBarMenu -Tag ([string]$s.Tag) }catch{} }); [void]$cm.Items.Add($mi) }
    foreach($i in $script:YumMiniItems){ & $add ('Show '+$i[1]) ('item:'+$i[0]) $true }
    [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator))
    & $add 'Show buttons (Free RAM, Open, hide)' 'buttons' $true
    & $add 'Lock position' 'lock' $true
    & $add 'Solid' 'op:0.97' $true
    & $add 'See-through (85%)' 'op:0.85' $true
    & $add 'See-through (70%)' 'op:0.7' $true
    [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator))
    & $add 'Free RAM now' 'free' $false
    & $add 'Open YUMRAM' 'open' $false
    & $add 'Hide to the tray icon' 'hide' $false
    return $cm
}

function Invoke-YumMiniBarMenu {
    param([string]$Tag)
    $mb=$script:Yum['MiniBar']
    if($Tag -like 'item:*'){
        $k=$Tag.Substring(5); $on=@(Get-YumMiniBarItems)
        $on=@(if($on -contains $k){ @($on | Where-Object { $_ -ne $k }) }else{ @($on)+$k })
        if(-not $on.Count){ $on=@('Ram') }   # never an empty bar
        $order=@('Ram','Cpu','Gpu','Disk','Net'); $on=@($order | Where-Object { $on -contains $_ })
        Update-YumConfigValue -Name MiniBarItems -Value ($on -join ',')
    }
    elseif($Tag -eq 'buttons'){ Update-YumConfigValue -Name MiniBarButtons -Value (-not ($script:Yum.Config['MiniBarButtons'] -ne $false)) }
    elseif($Tag -eq 'lock'){ Update-YumConfigValue -Name MiniBarLocked -Value (-not [bool]$script:Yum.Config['MiniBarLocked']) }
    elseif($Tag -like 'op:*'){ Update-YumConfigValue -Name MiniBarOpacity -Value ([double]$Tag.Substring(3)) }
    elseif($Tag -eq 'free'){ if(Request-YumMemoryReclaim -Mode Quick){ $script:Yum.TrayReclaimPending=$true } ; return }
    elseif($Tag -eq 'open'){ Show-YumFromMiniBar; return }
    elseif($Tag -eq 'hide'){ if($null -ne $script:Yum.TrayIcon -and $mb){ $mb.Window.Hide() }; return }
    Set-YumMiniBarLayout
}