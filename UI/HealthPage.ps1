#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.21.0: Health check page (Core\HealthCheck.ps1 does the work in a background runspace). The score card has its own
# progress bar (Intelligence style), so the shell's shared bar stays hidden here.

# 5.27.0 (user: "a simplified view and a detailed one - simple for people who don't really know computers, detailed for
# people like me"): Simple shows only what needs you, in plain words, plus one line for everything that is fine;
# Detailed shows every check with all its numbers. One setting for Health check and Security, remembered.
function Get-YumViewMode { $m=''; try{ $m=[string]$script:Yum.Config['ViewMode'] }catch{}; if($m -eq 'Detailed'){ return 'Detailed' }; return 'Simple' }
function Select-YumSimpleRows {
    param([object[]]$Rows,[string]$What='checks')
    $all=@($Rows | Where-Object { $null -ne $_ })
    $need=@($all | Where-Object { [string]$_.State -in 'Bad','Warning' -or ($null -ne $_.PSObject.Properties['Known'] -and [bool]$_.Known) -or [string]$_.Area -eq 'Speed' })
    # 5.29.3 (Q-064): a check that gave no answer is not "fine". Those come on one line of their own, by name.
    $none=@(@($all | Where-Object { $null -ne $_.PSObject.Properties['NotMade'] -and [bool]$_.NotMade -and $need -notcontains $_ }))
    $fine=$all.Count-$need.Count-$none.Count
    if($none.Count){ $need+=[pscustomobject]@{Area='';Name=$(if($none.Count -eq 1){'1 check gave no answer'}else{'{0} checks gave no answer' -f $none.Count});State='Info';StateText='Not checked';Text=((@($none | ForEach-Object { ([string]$_.Name) -replace ':? not checked$','' }) -join ', ')+'.');Advice='That doesn''t mean something is wrong, but YUMRAM can''t say these are fine. Detailed view shows why for each.';Page='';Action='';ActionText='';Count=$none.Count;Known=$false;OriginalState='Info';OriginalStateText='Not checked';OriginalAdvice='';Data=$null;NotMade=$true} }
    if($fine -gt 0){ $need+=[pscustomobject]@{Area='';Name=$(if($need.Count){'{0} other {1} are fine' -f $fine,$What}else{'All {0} {1} are fine' -f $fine,$What});State='Good';StateText='All good';Text='Switch to Detailed view (top right) to see each one with its numbers.';Advice='Nothing to do here. Detailed view lists every check with what YUMRAM measured.';Page='';ActionText='';Count=0;Known=$false;OriginalState='Good';OriginalStateText='';Action='';Data=$null;Summary=$true} }
    return $need
}
function Update-YumViewModeButtons {
    $mode=Get-YumViewMode
    foreach($k in 'Health','Security','Vpn'){ try{ $pg=$script:Yum.Pages[$k]; if($pg -and $pg.Window.Tag){ $b=$pg.Window.Tag.Ui['ViewMode']; if($b){ $b.Content=$(if($mode -eq 'Simple'){'Detailed view'}else{'Simple view'}) } } }catch{} }
}
function Switch-YumViewMode {
    $new=if((Get-YumViewMode) -eq 'Simple'){'Detailed'}else{'Simple'}
    Update-YumConfigValue -Name ViewMode -Value $new
    try{ $pg=$script:Yum.Pages['Health']; if($pg -and $pg.Window.Tag){ Update-YumHealthView -State $pg.Window.Tag } }catch{}
    try{ $pg=$script:Yum.Pages['Security']; if($pg -and $pg.Window.Tag){ Update-YumSecurityList -State $pg.Window.Tag } }catch{}
    try{ $pg=$script:Yum.Pages['Vpn']; if($pg -and $pg.Window.Tag){ Update-YumSecurityList -State $pg.Window.Tag } }catch{}   # 5.27.8: the VPN page has a simple view too
    Update-YumViewModeButtons
    try{ Show-YumToast -Text $(if($new -eq 'Simple'){'Simple view: only what needs you'}else{'Detailed view: every check with its numbers'}) }catch{}
}

function Update-YumHealthView {
    param([hashtable]$State)
    $ui=$State.Ui; $r=$State['Report']
    $rank=@{Bad=0;Warning=1;Info=2;Good=3}
    $rows=@(); if($r){ $rows=@(@($r.Items) | Sort-Object @{Expression={ $rank[[string]$_.State] }},@{Expression={ [array]::IndexOf(@($r.Items),$_) }}) }
    # 5.24.0: the speed & latency test's lines come after the health lines (they do not change the score).
    $speed=@($State['SpeedRows'] | Where-Object { $null -ne $_ }); if($speed.Count){ $rows=@($rows+$speed) }
    if((Get-YumViewMode) -eq 'Simple'){ $rows=@(Select-YumSimpleRows -Rows $rows -What 'checks') }
    # 5.28.8 (group 7, 1b): the warning bars first; then (REVIEW #4) only one filled button in view - the red bar's, or
    # else the first "Fix this" card's. Every other card button is outlined.
    $fixBar=$false; try{ $fixBar=[bool](Update-YumHealthBars -State $State) }catch{}
    Set-YumHealthFilledRow -Rows $rows -FixBarShowing $fixBar
    $sel=$ui.Items.SelectedItem
    $ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=$rows
    if($null -ne $sel){ $pick=$rows | Where-Object { $_.Name -eq $sel.Name } | Select-Object -First 1; if($pick){ $ui.Items.SelectedItem=$pick } }
    if($null -eq $ui.Items.SelectedItem -and $rows.Count){ $ui.Items.SelectedIndex=0 }
    # 5.27.8: Simple view = cards with their own button; Detailed keeps the list and the side panel.
    try{ $simple=((Get-YumViewMode) -eq 'Simple'); $ui.SimpleHealth.Visibility=$(if($simple){'Visible'}else{'Collapsed'}); $ui.DetailHealth.Visibility=$(if($simple){'Collapsed'}else{'Visible'}); $ui.SimpleHealthItems.ItemsSource=$null; if($simple){ $ui.SimpleHealthItems.ItemsSource=$rows } }catch{}
    if([bool]$State['Busy']){ return }
    if($null -eq $r){ $ui.Score.Text='--'; $ui.ScoreLabel.Text='not checked'; $ui.Status.Text='Ready'; $ui.Detail.Text='Press Run health check.'; $ui.Bar.Value=0; $ui.Counts.Text=''; return }
    $ui.Score.Text=[string]$r.Score; $ui.ScoreLabel.Text=[string]$r.Label
    $col=if($r.Score -ge 90){'Success'}elseif($r.Score -ge 75){'Brand'}elseif($r.Score -ge 55){'Warning'}else{'Danger'}
    try{ $ui.Score.Foreground=$ui.Score.TryFindResource($col) }catch{}
    $none=(Get-YumHealthNotMade -Items @($r.Items)).Count   # 5.29.3 (Q-064): said next to the score, never "All good"
    $ui.Status.Text=$(if($r.Bad){'{0} thing{1} to fix' -f $r.Bad,$(if($r.Bad -eq 1){''}else{'s'})}elseif($r.Warning){'{0} thing{1} worth a look' -f $r.Warning,$(if($r.Warning -eq 1){''}else{'s'})}elseif($none){'Nothing wrong found'}else{'All good'})
    try{ $ui.Status.Foreground=$ui.Status.TryFindResource($(if($r.Bad){'Danger'}elseif($r.Warning){'Warning'}elseif($none){'Info'}else{'Success'})) }catch{}
    $ui.Detail.Text=('Checked {0:g}. {1}' -f [datetime]$r.Checked,$(if((Get-YumViewMode) -eq 'Simple'){'Many cards have a button that takes you to the right page.'}else{'Click a line to see what it means. Many have a button that takes you to the right page.'}))
    $ui.Counts.Text=('{0} to fix  •  {1} worth a look  •  {2} good' -f $r.Bad,$r.Warning,@($r.Items | Where-Object { $_.State -eq 'Good' }).Count)+$(if($none){'  •  {0} not checked' -f $none}else{''})
    $ui.Bar.IsIndeterminate=$false; $ui.Bar.Value=100
    $ui.Details.Text=('Health score {0} ({1}) • {2} checks • {3:T}' -f $r.Score,$r.Label,@($r.Items).Count,[datetime]$r.Checked)
}

function Set-YumHealthFilledRow {
    # REVIEW #4 (5.28.8): one filled button in view. Each row gets Filled: true only for the first "Fix this" row with a
    # button, and for none while a red warning bar (its button is filled) is showing.
    param([object[]]$Rows,[bool]$FixBarShowing=$false)
    $done=$FixBarShowing
    foreach($r in @($Rows | Where-Object { $null -ne $_ })){
        $f=(-not $done -and [string]$r.State -eq 'Bad' -and [string]$r.Page -and [string]$r.ActionText)
        if($f){ $done=$true }
        try{ $r | Add-Member -NotePropertyName Filled -NotePropertyValue $f -Force }catch{}
    }
}

function Update-YumHealthBars {
    # 5.28.8 (group 7, 1b): the shared warning bar at the top of the page for what Health check can act on here:
    #   red   "Drive D: is reporting errors and may fail."  [Open drive D:]  (opens it in File Explorer to copy files off)
    #   amber "Windows needs a restart to finish installing updates."  [Restart now]  (asks first)
    # They go away by themselves once the next check no longer finds the problem. Returns $true while the red one shows.
    param([hashtable]$State)
    $ui=$State.Ui; if($null -eq $ui['DriveBar']){ return $false }
    $items=@(); try{ if($State['Report']){ $items=@(@($State.Report.Items) | Where-Object { $null -ne $_ -and -not [bool]$_.Known }) } }catch{}
    $drive=@($items | Where-Object { [string]$_.Page -like 'opendrive:*' -and [string]$_.State -eq 'Bad' }) | Select-Object -First 1
    if($null -ne $drive){
        $l=([string]$drive.Page).Substring(10)
        Set-YumInfoBar -Bar $ui.DriveBar -Kind Fix -Bold ('Drive {0} is reporting errors and may fail.' -f $l) -Text 'Copy anything important from it to another drive soon.' -ButtonText ('Open drive {0}' -f $l)
        $ui.DriveBarFix.Tag=@{State=$State;Row=$drive}
    } else { Hide-YumInfoBar -Bar $ui.DriveBar }
    $restart=@($items | Where-Object { [string]$_.Page -eq 'restart' }) | Select-Object -First 1
    if($null -ne $restart){
        $rw=Get-YumRestartBarWords -Name ([string]$restart.Name)   # 5.29.3 (line 206): says "updates" only when Windows' own updates wait
        Set-YumInfoBar -Bar $ui.RestartBar -Kind Look -Bold $rw.Bold -Text $rw.Text -ButtonText 'Restart now'
        $ui.RestartBarFix.Tag=@{State=$State;Row=$restart}
    } else { Hide-YumInfoBar -Bar $ui.RestartBar }
    return ($null -ne $drive)
}

function Open-YumDriveInExplorer {
    # Opens a drive ("D:") in File Explorer, Windows' own file window - for copying files off a failing drive.
    param([string]$Drive)
    if($Drive -notmatch '^([A-Za-z]):?\\?$'){ return $false }
    $root=$Matches[1].ToUpperInvariant()+':\'
    if(-not [IO.Directory]::Exists($root)){ try{ Show-YumToast -Kind Warn -Text ('Drive {0} isn''t available right now. Check that it is plugged in.' -f $root.TrimEnd('\')) }catch{}; return $false }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"{0}"' -f $root)
    return $true
}

function Invoke-YumRestartForUpdates {
    # 5.28.8 (group 7, 1b): Restart now, for updates waiting on a restart. Asks first; Later is the default answer.
    # "YUMRAM opens again" is only said when YUMRAM is set to start with Windows (Settings).
    $back=$false; try{ $back=[bool]$script:Yum.Config['StartWithWindows'] }catch{}
    $msg='Save your work first.'+$(if($back){' YUMRAM opens again after the restart.'}else{''})
    if(-not (Confirm-YumSafeAction -Title 'YUMRAM - Restart' -Heading 'Restart now?' -Message $msg -OkText 'Restart now' -CancelText 'Later')){ return $false }
    try{ Write-YumLog 'Restarting Windows to finish updates (asked on the Health check page).' }catch{}
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\shutdown.exe') -ArgumentList '/r','/t','0' -WindowStyle Hidden
    return $true
}

function Update-YumHealthExplanation {
    param([hashtable]$State)
    $ui=$State.Ui; $i=$ui.Items.SelectedItem; if($null -eq $i){ return }
    $ui.ExplainTitle.Text=[string]$i.Name; $ui.ExplainText.Text=[string]$i.Text
    $ui.ExplainAdviceLabel.Visibility=$(if([string]$i.Advice){'Visible'}else{'Collapsed'}); $ui.ExplainAdvice.Text=[string]$i.Advice
    $ui.Act.Visibility=$(if([string]$i.Page){'Visible'}else{'Collapsed'}); $ui.Act.Content=[string]$i.ActionText; $ui.Act.Tag=$State
    # 5.28.8 (REVIEW #4): the button is filled only for a "Fix this" line, and not while a red warning bar shows its own.
    try{ $fill=([string]$i.State -eq 'Bad' -and -not ($null -ne $ui['DriveBar'] -and $ui.DriveBar.Visibility -eq 'Visible')); $ui.Act.Style=$ui.Act.TryFindResource($(if($fill){'PrimaryButton'}else{'GhostButton'})) }catch{}
    # 5.27.0: mark a problem you cannot fix now as known (it stops lowering the score) / count it again.
    $isKnown=$false; $orig=''; try{ $isKnown=[bool]$i.Known; $orig=[string]$i.OriginalState }catch{}
    $ui.Known.Visibility=$(if($isKnown -or $orig -in 'Bad','Warning'){'Visible'}else{'Collapsed'}); $ui.Known.Content=$(if($isKnown){'Count it again'}else{'Mark as known problem'}); $ui.Known.Tag=$State
}

function Start-YumHealthCheck {
    param([hashtable]$State)
    if([bool]$State['Busy']){ return }
    $ui=$State.Ui
    $pr=[hashtable]::Synchronized(@{Done=0;Total=0;Step='Starting…';Cancel=$false})
    $State.Busy=$true; $State.Progress=$pr; $State.Started=Get-Date
    $ui.Reload.IsEnabled=$false; $ui.Status.Text='Checking your PC'; try{ $ui.Status.Foreground=$ui.Status.TryFindResource('Brand') }catch{}
    $ui.Bar.IsIndeterminate=$true; $ui.Detail.Text='Starting…'; $ui.Details.Text='Health check running…'
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param([string]$Root,$Y,$P) try{ [void][YumRamBackground]::Enter() }catch{};
        $mods=@('Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\Intelligence.ps1','Core\Native.ps1','Core\Safety.ps1','Core\ProcessGuide.ps1','Core\Purpose.ps1','Core\Startup.ps1','Core\StartupDelay.ps1','Core\Elevation.ps1','Core\WindowsBloat.ps1','Core\DiskCleanup.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\Vpn.ps1','Core\ClamAv.ps1','Core\YumScan.ps1','Core\DeviceUpdates.ps1','Core\HealthCheck.ps1')
        foreach($m in $mods){ $f=Join-Path $Root $m; if(Test-Path -LiteralPath $f){ try{ . $f }catch{} } }
        $script:Yum=$Y
        Get-YumHealthReport -Progress $P
    }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($pr)
    $h=$ps.BeginInvoke()
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=@{State=$State;Ps=$ps;Handle=$h;P=$pr}
    $t.Add_Tick({param($s,$e)
        $c=$s.Tag; $st=$c.State; $p=$c.P; $ui=$st.Ui
        if(-not $c.Handle.IsCompleted){
            if([int]$p.Total -gt 0){ $ui.Bar.IsIndeterminate=$false; $ui.Bar.Value=[math]::Min(99,100.0*([int]$p.Done+0.3)/[int]$p.Total) }
            $ui.Detail.Text=('Checking {0}…  ({1} of {2})' -f $p.Step,[math]::Min([int]$p.Total,[int]$p.Done+1),[int]$p.Total)
            return
        }
        $s.Stop(); $res=$null
        $err=$null; try{ $res=$c.Ps.EndInvoke($c.Handle) | Select-Object -Last 1 }catch{ $err=$_; try{ Write-YumLogException -Context 'Health check failed' -Exception $_.Exception }catch{} }
        try{ $c.Ps.Dispose() }catch{}
        $st.Busy=$false; $st.Progress=$null; $ui.Reload.IsEnabled=$true
        if($null -ne $res){ $st.Report=$res; try{ Save-YumHealthLast -Report $res }catch{}; $script:Yum['LastHealthLink']=[datetime]::MinValue; try{ Update-YumHealthLink }catch{} } else { $ui.Status.Text='Not checked'; $ui.Detail.Text='The health check stopped before it finished.'   # 5.28.8 (group 7, part 4): Try again and Copy details instead of a pointer to the log
            if(Test-YumPageShowing -Window $st.Window){ [void](Show-YumProblem -Heading 'The health check stopped before it finished.' -Message 'Nothing was changed on this PC.' -ErrorInfo $err -Context 'Health check' -ActionText 'Try again' -OnAction { param($a) Start-YumHealthCheck -State $a } -ActionArgument $st) } }
        Update-YumHealthView -State $st
        try{ if($null -ne $res){ Show-YumToast -Text (Get-YumHealthToastText -Report $res) } }catch{}
        Start-YumHealthPendingTest -State $st
    })
    $t.Start()
}

function Get-YumHealthToastText {
    param($Report)
    $n=(Get-YumHealthNotMade -Items @($Report.Items)).Count   # 5.29.3 (Q-064)
    return ('Health score {0} - {1}{2}' -f $Report.Score,$Report.Label,$(if($n){' ({0} not checked)' -f $n}else{''}))
}

function Start-YumHealthPendingTest {
    # 5.28.6 (GitHub #40): Diagnostics > Tests opens Health check, which starts a full check first - the test asked for
    # waited for it and was then dropped. It is queued (State.PendingTest) and starts as soon as the check is done.
    param([hashtable]$State)
    try{
        $want=[string]$State['PendingTest']; if(-not $want -or [bool]$State['Busy'] -or [bool]$State['SpeedBusy']){ return }
        $State['PendingTest']=$null
        if($want -eq 'stability'){ Start-YumStabilityRun -State $State }else{ Start-YumSpeedTest -State $State }
    }catch{ try{ Write-YumLogException -Context 'Queued health test' -Exception $_.Exception }catch{} }
}

function Switch-YumHealthKnown {
    # Mark a problem as known / count it again - the Detailed side panel and (5.28.6, GitHub #40) the Simple cards.
    param([hashtable]$State,$Item)
    $r=$State['Report']; if($null -eq $Item -or $null -eq $r){ return }
    $mark=-not [bool]$Item.Known
    Set-YumHealthKnown -Item $Item -Known $mark
    $items=@(Set-YumHealthKnownStates -Items @($r.Items)); $sc=Get-YumHealthScore -Items $items
    $State.Report=[pscustomobject]@{Items=$items;Score=$sc.Score;Label=$sc.Label;Bad=$sc.Bad;Warning=$sc.Warning;Checked=$r.Checked}
    try{ Save-YumHealthLast -Report $State.Report }catch{}; $script:Yum['LastHealthLink']=[datetime]::MinValue; try{ Update-YumHealthLink }catch{}; try{ $script:Yum['NavBadgeRefresh']=[datetime]::MinValue; Update-YumNavBadges }catch{}
    Update-YumHealthView -State $State; Update-YumHealthExplanation -State $State
    $State.Ui.Details.Text=$(if($mark){'"{0}" is marked as a known problem - health score now {1}.' -f $Item.Name,$sc.Score}else{'"{0}" counts again - health score now {1}.' -f $Item.Name,$sc.Score})
}

function Start-YumSpeedTest {
    # 5.24.0: RAM / CPU cache latency, RAM and graphics-link facts - in the background, ~8 s.
    param([hashtable]$State)
    if([bool]$State['SpeedBusy']){ return }
    $ui=$State.Ui; $State.SpeedBusy=$true; $ui.SpeedTest.IsEnabled=$false; $ui.SpeedTest.Content='  Measuring…'
    $pr=[hashtable]::Synchronized(@{Done=0;Total=6;Step='Starting…'})
    if(-not [bool]$State['Busy']){ $ui.Status.Text='Measuring speed'; try{ $ui.Status.Foreground=$ui.Status.TryFindResource('Brand') }catch{}; $ui.Bar.IsIndeterminate=$false; $ui.Bar.Value=5 }
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$P) foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Games.ps1','Core\Benchmark.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; Get-YumSpeedReport -Progress $P }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($pr)
    $h=$ps.BeginInvoke()
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=@{State=$State;Ps=$ps;Handle=$h;P=$pr}
    $t.Add_Tick({param($s,$e)
        $c=$s.Tag; $st=$c.State; $ui=$st.Ui
        if(-not $c.Handle.IsCompleted){ if(-not [bool]$st['Busy']){ $ui.Bar.Value=[math]::Min(95,100.0*([int]$c.P.Done+0.5)/[int]$c.P.Total); $ui.Detail.Text=('Measuring {0}… (other programs make the numbers a little higher)' -f $c.P.Step) }; return }
        $s.Stop(); $res=$null
        $err=$null; try{ $res=$c.Ps.EndInvoke($c.Handle) | Select-Object -Last 1 }catch{ $err=$_; try{ Write-YumLogException -Context 'Speed test failed' -Exception $_.Exception }catch{} }
        try{ $c.Ps.Dispose() }catch{}
        $st.SpeedBusy=$false; $ui.SpeedTest.IsEnabled=$true; $ui.SpeedTest.Content='  Speed & latency test'
        if($null -ne $res){ $st.SpeedRows=@($res.Items); $ui.Details.Text=('Speed test {0:T}: RAM {1:N0} ns • L1 {2:N1} • L2 {3:N1} • L3 {4:N0} ns' -f $res.Checked,$res.RamNs,$res.L1,$res.L2,$res.L3) } else { $ui.Details.Text='The speed test stopped before it finished.'; [void](Show-YumProblem -Heading 'The speed test stopped before it finished.' -ErrorInfo $err -Context 'Speed and latency test' -ActionText 'Try again' -OnAction { param($a) Start-YumSpeedTest -State $a } -ActionArgument $st) }
        Update-YumHealthView -State $st
        try{ $first=@($st.SpeedRows)[0]; if($first){ $ui.Items.SelectedItem=$first; $ui.Items.ScrollIntoView($first) } }catch{}
        Start-YumHealthPendingTest -State $st
    })
    $t.Start()
}

function Show-YumStabilityChoice {
    # 5.28.7 (user: "do it itself like OCCT"): one click picks how long YUMRAM's own test runs - 2 minutes, 15 minutes or
    # 1 hour (OCCT and Prime95 offer the same short / long split). Returns the minutes, or 0 for Cancel.
    $xaml=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM - Stability test" UseLayoutRounding="True" Width="540" SizeToContent="Height" WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{StaticResource UiFont}" FontSize="14">
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="How long should the test run?" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="{StaticResource Text}"/>
    <TextBlock Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,6,0,14" Text="The processor, graphics card and part of the free memory run at full load and every answer is checked. Fans get loud and the PC is slow meanwhile. Save your work first; you can stop the test at any time."/>
    <Button x:Name="Q2" AutomationProperties.Name="2 minutes - quick check" Style="{StaticResource PrimaryButton}" HorizontalContentAlignment="Stretch" Padding="16,10" Margin="0,0,0,8">
      <StackPanel><TextBlock Text="2 minutes - quick check" FontWeight="SemiBold" FontSize="15"/><TextBlock Text="Recommended. Finds most overheating and unstable settings." TextWrapping="Wrap" FontWeight="Normal"/></StackPanel>
    </Button>
    <Button x:Name="Q15" AutomationProperties.Name="15 minutes - thorough" HorizontalContentAlignment="Stretch" Padding="16,10" Margin="0,0,0,8">
      <StackPanel><TextBlock Text="15 minutes - thorough" FontWeight="SemiBold" FontSize="15"/><TextBlock Text="After a RAM upgrade, a BIOS change or new parts." TextWrapping="Wrap" Style="{StaticResource Caption}"/></StackPanel>
    </Button>
    <Button x:Name="Q60" AutomationProperties.Name="1 hour - crash hunting" HorizontalContentAlignment="Stretch" Padding="16,10" Margin="0,0,0,8">
      <StackPanel><TextBlock Text="1 hour - crash hunting" FontWeight="SemiBold" FontSize="15"/><TextBlock Text="For an overclock or undervolt, or crashes that only come after a while. Also checks the power supply." TextWrapping="Wrap" Style="{StaticResource Caption}"/></StackPanel>
    </Button>
    <Button x:Name="Cancel" Content="Cancel" HorizontalAlignment="Right" MinWidth="100" Margin="0,6,0,0" IsCancel="True"/>
  </StackPanel>
</Window>
'@
    try{
        $w=[Windows.Markup.XamlReader]::Parse($xaml)
        $pick=@{Minutes=0;Window=$w}
        foreach($n in 'Q2','Q15','Q60'){ $b=$w.FindName($n); $b.Tag=@{Pick=$pick;Minutes=[int]$n.Substring(1)}; $b.Add_Click({param($s,$e) $s.Tag.Pick.Minutes=$s.Tag.Minutes; $s.Tag.Pick.Window.Close() }) }
        $w.FindName('Cancel').Tag=$w; $w.FindName('Cancel').Add_Click({param($s,$e) $s.Tag.Close() })
        try{ $w.Owner=$script:Yum.Window }catch{}
        [void]$w.ShowDialog()
        return [int]$pick.Minutes
    }catch{
        try{ Write-YumLogException -Context 'Stability test length choice' -Exception $_.Exception }catch{}
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,"Run the 2-minute stability test now?`n`nThe processor, graphics card and part of the free RAM run at full load (fans get loud). Save your work first.",'YUMRAM - Stability test',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
        return $(if($ans -eq [System.Windows.MessageBoxResult]::OK){2}else{0})
    }
}

function Start-YumStabilityRun {
    # 5.27.0: YUMRAM's own CPU / RAM stability test in the background; the score card's bar shows its progress.
    # 5.28.7: also the graphics card, and 2 minutes / 15 minutes / 1 hour (Show-YumStabilityChoice).
    param([hashtable]$State,[int]$Minutes=0)
    if([bool]$State['SpeedBusy'] -or [bool]$State['Busy']){ return }
    if($Minutes -le 0){ $Minutes=Show-YumStabilityChoice }
    if($Minutes -le 0){ return }
    $ui=$State.Ui; $State.SpeedBusy=$true; $ui.Reload.IsEnabled=$false
    $pr=[hashtable]::Synchronized(@{Done=0;Total=100;Step='Starting…';Cancel=$false})
    # 5.28.7: while it runs, the Speed & latency button is the Stop button (a 1-hour test must be stoppable).
    $State.StabilityP=$pr; $ui.SpeedTest.Content='  Stop stability test'; $ui.SpeedTest.IsEnabled=$true
    $ui.Status.Text='Stability test running'; try{ $ui.Status.Foreground=$ui.Status.TryFindResource('Brand') }catch{}; $ui.Bar.IsIndeterminate=$false; $ui.Bar.Value=2
    try{ Write-YumLog ('Stability test started: {0} min' -f $Minutes) }catch{}
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$P,[int]$M) foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\LiveReadings.ps1','Core\Benchmark.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; Invoke-YumStabilityTest -Progress $P -Minutes $M }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($pr).AddArgument($Minutes)
    $h=$ps.BeginInvoke()
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(500); $t.Tag=@{State=$State;Ps=$ps;Handle=$h;P=$pr}
    $t.Add_Tick({param($s,$e)
        $c=$s.Tag; $st=$c.State; $ui=$st.Ui
        if(-not $c.Handle.IsCompleted){
            $ui.Bar.Value=[math]::Min(98,100.0*[int]$c.P.Done/[math]::Max(1,[int]$c.P.Total))
            $left=[math]::Max(0,[int]$c.P.Total-[int]$c.P.Done)
            $ui.Detail.Text=('Stability test: {0}  •  about {1} left' -f $c.P.Step,$(if($left -ge 120){'{0} min' -f [math]::Ceiling($left/60)}else{'{0} s' -f $left}))
            return
        }
        $s.Stop(); $res=$null; $err=$null; try{ $res=$c.Ps.EndInvoke($c.Handle) | Select-Object -Last 1 }catch{ $err=$_; try{ Write-YumLogException -Context 'Stability test failed' -Exception $_.Exception }catch{} }; try{ $c.Ps.Dispose() }catch{}
        $st.SpeedBusy=$false; $st.StabilityP=$null; $ui.SpeedTest.IsEnabled=$true; $ui.SpeedTest.Content='  Speed & latency test'; $ui.Reload.IsEnabled=$true
        if($null -ne $res){
            $keep=@($st['SpeedRows'] | Where-Object { $null -ne $_ -and [string]$_.Page -ne 'stability' -and [string]$_.Name -notmatch '^(Stability test|Under full load|Graphics card(:| stable| FOUND| FAILED| did not finish))' })
            $st.SpeedRows=@(@($res.Items)+$keep)
            $ui.Details.Text=[string]@($res.Items)[0].Name
            try{ Show-YumToast -Text ([string]@($res.Items)[0].Name) }catch{}
            try{ Write-YumLog ('Stability test: {0} (CPU errors {1}, RAM errors {2}, hottest {3})' -f [string]@($res.Items)[0].Name,$res.CpuErrors,$res.RamErrors,$res.MaxTemp) }catch{}
        } else { $ui.Details.Text='The stability test stopped before it finished.'; [void](Show-YumProblem -Heading 'The stability test stopped before it finished.' -ErrorInfo $err -Context 'Stability test' -ActionText 'Try again' -OnAction { param($a) Start-YumStabilityRun -State $a } -ActionArgument $st) }
        Update-YumHealthView -State $st
        try{ $first=@($st.SpeedRows)[0]; if($first){ $ui.Items.SelectedItem=$first; $ui.Items.ScrollIntoView($first) } }catch{}
        Start-YumHealthPendingTest -State $st
    })
    $t.Start()
}

function Invoke-YumHealthAction {
    # A line's button: a YUMRAM page, or (5.24.0) run a program / install one with winget / open a web page.
    param([hashtable]$State,$Item)
    $pg=[string]$Item.Page; if(-not $pg){ return }
    if($pg -eq 'stability'){ Start-YumStabilityRun -State $State; return }
    if($pg -like 'run:*'){ Start-Process -FilePath $pg.Substring(4); return }
    if($pg -like 'url:*'){ Start-Process $pg.Substring(4); return }
    if($pg -like 'diskusage:*'){ Show-YumDiskUsage -Path $pg.Substring(10); return }   # 5.28.8: a full drive other than C:
    # 5.28.8 (group 7, 1b): a failing drive opens in File Explorer (to copy files off); Restart now asks first.
    if($pg -like 'opendrive:*'){ Open-YumDriveInExplorer -Drive $pg.Substring(10); return }
    if($pg -eq 'restart'){ [void](Invoke-YumRestartForUpdates); return }
    if($pg -eq 'threatdb'){
        # 5.28.3 (user: "took me to security but no where to update"): the button updates the threat database itself,
        # on the Security page so its progress and result show there.
        Open-YumPage -Key 'Security'
        $st=$script:YumSecurityState
        if($null -ne $st -and $null -ne $st['Ui']){ Start-YumClamDbUpdate -State $st }
        return
    }
    # 5.28.7: the 'winget:' button (it installed OCCT) is gone - YUMRAM's own stability test covers the graphics card too.
    Open-YumPage -Key $pg
}

function Get-YumHealthLastPath { return (Join-Path ([string]$script:Yum.ConfigDirectory) 'health-last.json') }
function Save-YumHealthLast {
    param($Report)
    $upd=0; $sec=0; foreach($i in @($Report.Items)){ try{ if($i.Area -eq 'Updates' -and $i.State -in 'Bad','Warning'){ $upd+=[int]$i.Count }; if($i.Area -in 'Security','Network' -and $i.State -in 'Bad','Warning'){ $sec+=[math]::Max(1,[int]$i.Count) } }catch{} }
    try{ ([pscustomobject]@{Score=$Report.Score;Label=$Report.Label;Bad=$Report.Bad;Warning=$Report.Warning;UpdatesCount=$upd;SecurityCount=$sec;NotMade=(Get-YumHealthNotMade -Items @($Report.Items)).Count;Checked=([datetime]$Report.Checked).ToString('o')} | ConvertTo-Json) | Set-Content -LiteralPath (Get-YumHealthLastPath) -Encoding UTF8 }catch{}
}
function Get-YumHealthLast {
    try{ $p=Get-YumHealthLastPath; if([IO.File]::Exists($p)){ return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } }catch{}
    return $null
}

function Show-YumHealth {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Health.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','Reload','SpeedTest','Known','ViewMode','SimpleHealth','DetailHealth','SimpleHealthItems','Score','ScoreLabel','Status','Detail','Counts','Bar','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Act','Close','Details','DriveBar','DriveBarFix','RestartBar','RestartBarFix'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "Health page control missing: $n" } }
        $state=@{Window=$window;Ui=$ui;Report=$null;Busy=$false;Progress=$null;Started=(Get-Date);SpeedRows=@();SpeedBusy=$false}
        $window.Tag=$state
        foreach($c in 'Items','Reload','SpeedTest','Known','ViewMode','Act','Close'){ $ui[$c].Tag=$state }
        # 5.28.8 (group 7, 1b): the warning bars' buttons run the line's own action (Tag = the line, set by Update-YumHealthBars).
        foreach($c in 'DriveBarFix','RestartBarFix'){ $ui[$c].Add_Click({param($s,$e) try{ $c=$s.Tag; if($c -is [hashtable] -and $null -ne $c.Row -and [string]$c.Row.Page){ Invoke-YumHealthAction -State $c.State -Item $c.Row } }catch{ try{ Write-YumLogException -Context 'Health warning bar' -Exception $_.Exception }catch{} } }) }
        $ui.ViewMode.Content=$(if((Get-YumViewMode) -eq 'Simple'){'Detailed view'}else{'Simple view'}); $ui.ViewMode.Add_Click({param($s,$e) try{ Switch-YumViewMode }catch{} })
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumHealthExplanation -State $s.Tag }catch{} })
        $ui.SimpleHealthItems.Tag=$state
        $ui.SimpleHealthItems.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $b=$e.OriginalSource; if(-not ($b -is [System.Windows.Controls.Button]) -or $null -eq $b.Tag){ return }
                 $row=$b.Tag
                 # 5.28.6 (GitHub #40): the cards' own "Mark as known" button (a worn battery had no button at all).
                 if([string]$b.Name -eq 'HKnown'){ Switch-YumHealthKnown -State $s.Tag -Item $row; return }
                 if([string]$row.Page){ Invoke-YumHealthAction -State $s.Tag -Item $row } }catch{ try{ Write-YumLogException -Context 'Health card button' -Exception $_.Exception }catch{} } })
        $ui.Act.Add_Click({param($s,$e) try{ $i=$s.Tag.Ui.Items.SelectedItem; if($i -and [string]$i.Page){ Invoke-YumHealthAction -State $s.Tag -Item $i } }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.Known.Add_Click({param($s,$e) try{ Switch-YumHealthKnown -State $s.Tag -Item $s.Tag.Ui.Items.SelectedItem }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.SpeedTest.Add_Click({param($s,$e) try{
            $p=$s.Tag['StabilityP']; if($null -ne $p){ $p.Cancel=$true; $s.Content='  Stopping…'; $s.IsEnabled=$false; $s.Tag.Ui.Details.Text='Stopping the stability test - the results so far are shown in a moment.'; return }
            Start-YumSpeedTest -State $s.Tag
        }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.Reload.Add_Click({param($s,$e) try{ Start-YumHealthCheck -State $s.Tag }catch{ $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        Update-YumHealthView -State $state
        Start-YumHealthCheck -State $state
        if(-not (Enter-YumPage -Key 'Health' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Health check' -ErrorInfo $_ -Context 'Health page failed' -OnRetry { Show-YumHealth }) }   # 5.28.9 (TODO 174)
}

function Update-YumHealthLink {
    # 5.21.1: the Overview header shows the last health score ("Health 75 · 1 to fix ›"); older than a week -> a nudge.
    $b=$script:Yum.Ui['HealthLink']; if($null -eq $b){ return }
    if(((Get-Date)-[datetime]$script:Yum['LastHealthLink']).TotalSeconds -lt 20){ return }
    $script:Yum['LastHealthLink']=Get-Date
    $h=$null; try{ $pg=$script:Yum.Pages['Health']; if($pg -and $pg.Window.Tag -and $pg.Window.Tag['Report']){ $r=$pg.Window.Tag.Report; $h=[pscustomobject]@{Score=$r.Score;Bad=$r.Bad;Warning=$r.Warning;Checked=$r.Checked;NotMade=(Get-YumHealthNotMade -Items @($r.Items)).Count} } }catch{}
    if($null -eq $h){ $h=Get-YumHealthLast }
    # 5.28.8 (group 7, 1a): no arrow at the end - it is a button that runs or shows the check, not a link.
    if($null -eq $h){ $b.Content='Run a health check'; return }
    $age=999; try{ $age=((Get-Date)-[datetime]$h.Checked).TotalDays }catch{}
    $what=if([int]$h.Bad){'{0} to fix' -f [int]$h.Bad}elseif([int]$h.Warning){'{0} to look at' -f [int]$h.Warning}elseif($null -ne $h.PSObject.Properties['NotMade'] -and [int]$h.NotMade){'{0} not checked' -f [int]$h.NotMade}else{'all good'}   # 5.29.3 (Q-064)
    $b.Content=if($age -gt 7){'Health {0} · checked {1:N0} days ago' -f [int]$h.Score,$age}else{'Health {0} · {1}' -f [int]$h.Score,$what}
    try{ $b.Foreground=$b.TryFindResource($(if([int]$h.Bad -or $age -gt 7){'Warning'}else{'Text'})) }catch{}
}

function Get-YumNavCounts {
    # 5.21.2: what the sidebar badges show - from the open pages when they have checked, else the last health check.
    $c=@{Health=-1;Security=-1;Updates=-1}
    $last=$null; try{ $last=Get-YumHealthLast }catch{}
    if($last){ try{ $c.Health=[int]$last.Bad }catch{}; try{ if($null -ne $last.PSObject.Properties['UpdatesCount']){ $c.Updates=[int]$last.UpdatesCount } }catch{}; try{ if($null -ne $last.PSObject.Properties['SecurityCount']){ $c.Security=[int]$last.SecurityCount } }catch{} }
    try{ $bg=$script:Yum['UpdatesBg']; if($bg -and [int]$bg.Count -ge 0 -and $null -eq $bg.Handle){ $c.Updates=[int]$bg.Count } }catch{}
    try{ $h=$script:Yum.Pages['Health']; if($h -and $h.Window.Tag -and $h.Window.Tag['Report']){ $c.Health=[int]$h.Window.Tag.Report.Bad } }catch{}
    try{ $u=$script:Yum.Pages['Updates']; if($u -and $u.Window.Tag -and $null -ne $u.Window.Tag['AppsDone'] -and $null -ne $u.Window.Tag['DevicesDone']){ $st=$u.Window.Tag; $c.Updates=@(@($st.Apps)+@($st.Devices) | Where-Object { $null -ne $_ -and $_.Action -in 'update','wu' -and [string]$_.StateText -ne 'Updated ' }).Count } }catch{}
    try{ $s=$script:Yum.Pages['Security']; if($s -and $s.Window.Tag -and $null -ne $s.Window.Tag['ThreatDone'] -and @($s.Window.Tag.Checks).Count){ $st=$s.Window.Tag; $c.Security=@(@($st.Checks)+@($st.Threats)+@($st.Net) | Where-Object { $null -ne $_ -and $_.State -in 'Bad','Warning' }).Count+@($st.ClamFound).Count } }catch{}
    return $c
}

function Update-YumNavBadges {
    $ui=$script:Yum.Ui; if($null -eq $ui -or $null -eq $ui['BadgeUpdates']){ return }
    if(((Get-Date)-[datetime]$script:Yum['NavBadgeRefresh']).TotalSeconds -lt 3){ return }
    $script:Yum['NavBadgeRefresh']=Get-Date
    $c=Get-YumNavCounts; $compact=[bool]$script:Yum['SidebarCompact']
    foreach($k in 'Health','Security','Updates'){
        $b=$ui['Badge'+$k]; $tx=$ui['Badge'+$k+'Text']; if($null -eq $b){ continue }
        $n=[int]$c[$k]
        if($n -le 0 -or $compact){ if($b.Visibility -ne 'Collapsed'){ $b.Visibility='Collapsed' }; continue }
        $tx.Text=$(if($n -gt 99){'99+'}else{[string]$n}); $b.Visibility='Visible'
        try{ $b.Background=$b.TryFindResource($(if($k -eq 'Health'){'Danger'}else{'Accent'})) }catch{}
        $b.ToolTip=switch($k){ 'Health'{'{0} thing{1} to fix in the last health check' -f $n,$(if($n -eq 1){''}else{'s'})}; 'Security'{'{0} thing{1} to fix or look at' -f $n,$(if($n -eq 1){''}else{'s'})}; default{'{0} update{1} waiting' -f $n,$(if($n -eq 1){''}else{'s'})} }
    }
}

function Invoke-YumHealthReminder {
    # 5.22.1: a gentle weekly nudge from the tray when the last health check is more than 7 days old (or never ran) -
    # not in the first 10 minutes after YUMRAM starts, at most every 3 days, never during a game. Off: HealthReminder=false.
    try{
        if($script:Yum.Config['HealthReminder'] -eq $false){ return }
        if(((Get-Date)-[datetime]$script:Yum['LastHealthReminderTick']).TotalMinutes -lt 10){ return }
        $script:Yum['LastHealthReminderTick']=Get-Date
        if($null -eq $script:Yum['StartedAt']){ $script:Yum['StartedAt']=Get-Date; return }
        if(((Get-Date)-[datetime]$script:Yum['StartedAt']).TotalMinutes -lt 10){ return }
        if((Get-YumGamePidToProtect -Snapshot $script:Yum.Snapshot) -gt 0){ return }
        $last=Get-YumHealthLast; $age=999; try{ if($last){ $age=((Get-Date)-[datetime]$last.Checked).TotalDays } }catch{}
        if($age -lt 7){ return }
        $nudged=[datetime]::MinValue; try{ if($script:Yum.Config['HealthReminderAt']){ $nudged=[datetime]$script:Yum.Config['HealthReminderAt'] } }catch{}
        if(((Get-Date)-$nudged).TotalDays -lt 3){ return }
        Update-YumConfigValue -Name HealthReminderAt -Value ((Get-Date).ToString('o'))
        $msg=if($last){'Your last health check was {0:N0} days ago. Open YUMRAM > Health check for a one-click look at updates, security, space and hardware.' -f $age}else{'Run YUMRAM''s health check once - one click checks updates, security, free space, startup and hardware.'}
        try{ Show-YumTrayNotice -Title 'YUMRAM - time for a health check' -Text $msg }catch{}
        try{ Write-YumLog 'Health check reminder shown.' }catch{}
    }catch{}
}
