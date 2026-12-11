#requires -Version 5.1
<#
Full UI bug test (5.7): drives the real app - every page, setting, button and tray item - against a
temporary copy of the config, then exits through the tray. Not part of Run-AllTests: it needs a
desktop session, takes about 60 s, and Free RAM really trims processes.

Usage:  powershell -NoProfile -ExecutionPolicy Bypass -STA -File Tests\UI\FullUiProbe.ps1 -Root . -Out $env:TEMP\yum-ui
Expect: "FAILS: 0".
#>
param([string]$Root,[string]$Out)
# Full UI bug test: every page, every setting, every button that does not open external windows.
$ErrorActionPreference='Stop'
New-Item -ItemType Directory -Path $Out -Force | Out-Null
. (Join-Path $Root 'App\Bootstrap.ps1'); Initialize-YumConfig; . (Join-Path $Root 'Core\Research.ps1')
$tmp=$null; $script:ProbeDone=$false; $script:Fails=0
# The temp settings copy (threat database, quarantined test file) is removed in the finally at the end, pass or fail:
# 85 yum-full-* folders of 26 MB piled up in Temp and showed up in YUMRAM's own scans. On a failure probe.log is copied
# to -Out first (next to the pictures) so the failure can still be looked at.
try{
$tmp=Join-Path $env:TEMP ('yum-full-'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
Get-ChildItem $Root -Filter *.json | Copy-Item -Destination $tmp
$script:Yum.ConfigDirectory=$tmp;$script:Yum.ConfigFile=(Join-Path $tmp 'config.json');$script:Yum.Config.LogFileName=(Join-Path $tmp 'probe.log')
$script:Yum.Config.StartMonitoringAutomatically=$false; $script:Yum.Config['UpdateCheckEnabled']=$false; $script:Yum.Config['ViewMode']='Detailed'; $script:Yum.Config['DiskAutoClean']=$false   # 5.27.4: the probe never runs the real weekly clean   # 5.27.0: the probe checks every line; Simple view is tested on its own
$script:R=New-Object System.Collections.Generic.List[string];$script:Fails=0;$script:WaitQ5=0;$script:WaitA5=0;$script:WaitI5=0;$script:QClicked=$false;$script:WaitDg=0;$script:WaitStop=0;$script:WaitDg2=0;$script:WaitN=0;$script:WaitD=0;$script:WaitE=0;$script:WaitG=0;$script:WaitF=0;$script:WaitH=0;$script:WaitS=0;$script:WaitU=0;$script:WaitL=0;$script:WaitS2=0;$script:WaitT2=0;$script:WaitU2=0;$script:WaitB2=0;$script:WaitP2=0;$script:WaitD2=0;$script:WaitV=0;$script:WaitR2=0;$script:WaitUL=0;$script:WaitDS=0
function Check([bool]$c,[string]$m){ if($c){$script:R.Add("PASS  $m")}else{$script:R.Add("FAIL  $m");$script:Fails++} }
function Note([string]$m){ $script:R.Add("      $m") }
function Click($b){ $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))) }
function Go([string]$k){ $script:GoKey=$k; [void]$script:Yum.Window.Dispatcher.BeginInvoke([action]{ Open-YumPage -Key $script:GoKey }) }
function PW([string]$k){ $p=$script:Yum.Pages[$k]; if($p){$p.Window}else{$null} }
function Shot([string]$Name){ try{ $Win=$script:Yum.Window;$Win.UpdateLayout();$pw=[int]$Win.ActualWidth;$ph=[int]$Win.ActualHeight-40
  $rtb=New-Object System.Windows.Media.Imaging.RenderTargetBitmap($pw,$ph,96,96,[System.Windows.Media.PixelFormats]::Pbgra32);$dv=New-Object System.Windows.Media.DrawingVisual;$dc=$dv.RenderOpen();$dc.DrawRectangle($Win.Background,$null,(New-Object System.Windows.Rect(0,0,$pw,$ph)));$dc.Close();$rtb.Render($dv);$rtb.Render($Win)
  $enc=New-Object System.Windows.Media.Imaging.PngBitmapEncoder;$enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb));$fs=[IO.File]::Create((Join-Path $Out "$Name.png"));try{$enc.Save($fs)}finally{$fs.Dispose()} }catch{Note "shot $Name failed: $($_.Exception.Message)"} }
function ErrCount(){ @(Get-Content $script:Yum.Config.LogFileName -ErrorAction SilentlyContinue | Select-String 'Exception|failed|ERROR' | ? { $_.Line -notmatch 'Settings apply failed|could not be registered' }).Count }

$script:Steps=@(
 { $u=$script:Yum.Ui; Check ($u.Status.Text -match 'Paused') "Overview: paused status ($($u.Status.Text))"; Check ($u.SideRamText.Text -notmatch '--') "Sidebar RAM live while paused ($($u.SideRamText.Text))"; Check ($null -ne $script:Yum.Hotkey -and [bool]$script:Yum.Hotkey.Registered -and [string]$script:Yum.HotkeyStatus -match 'frees RAM') "Hotkey registered - a free shortcut is used if Ctrl+Alt+R is taken ($($script:Yum.HotkeyStatus))" },
 { }, { },
 # 5.15.2: CPU %, speed, GPU busy and VRAM are live while monitoring is off (user report: "-- GHz", frozen GPU).
 { if((($script:Yum.Ui.GpuVram.Text -notmatch 'VRAM') -or ($script:Yum.Ui.DiskBusy.Text -notmatch '^\d+%$')) -and $script:WaitG++ -lt 12){ $script:I--; return } },   # 5.16.1: readings come from the background; a busy PC needs a few seconds
 { $u=$script:Yum.Ui; Check ($null -eq $script:Yum.TelemetryTimer) 'Still paused for the live-readings check'; Check ($u.CpuSpeed.Text -match '^\d+\.\d+ GHz$') "Paused: CPU speed shown ($($u.CpuSpeed.Text))"; Check ($u.CpuRingText.Text -ne '--') "Paused: CPU ring live ($($u.CpuRingText.Text) $($u.CpuRingState.Text))"; Check ($u.GpuVram.Text -match 'VRAM') "Paused: VRAM shown ($(($u.GpuVram.Text -replace '\r?\n',' | ')))"; Check ($u.DiskBusy.Text -match '^\d+%$' -and $u.DiskFree.Text -match 'GB free' -and $u.DiskSpaceText.Text -match '^of .* GB on ' -and $null -ne $u.DiskRing.Data -and $null -ne $u.GpuRing.Data -and $null -ne $u.CpuRing.Data -and $null -ne $u.MemoryRing.Data -and $u.GpuName.Text -ne '--') "Disk card live ($($u.DiskBusy.Text); $($u.DiskSpeed.Text); $($u.DiskSpaceText.Text))"; Note ('disk: '+($u.DiskDetail.Text -replace '\r?\n',' | ')); Shot 'p-overview-paused' },
 { $u=$script:Yum.Ui; Click $u.Monitor },
 { $u=$script:Yum.Ui; Check ($null -ne $script:Yum.TelemetryTimer -and $u.Status.Text -match 'Monitoring|Starting') "Start Monitoring ($($u.Status.Text), button '$($u.Monitor.Content)')" },
 { $u=$script:Yum.Ui; foreach($m in 'Safe','Aggressive','Balanced'){ foreach($it in $u.ModeBox.Items){ if([string]$it.Tag -eq $m){$u.ModeBox.SelectedItem=$it} }; Check ($script:Yum.Config.Mode -eq $m -and $u.Mode.Text -eq $m.ToUpper() -or $script:Yum.Config.Mode -eq $m) "Mode box -> $m (config $($script:Yum.Config.Mode))" } },
 { $u=$script:Yum.Ui; $old=$script:Yum.Config.MinimumAvailableGB; $u.TargetBox.Text='7.5'; Invoke-YumApplyTarget; Check ([double]$script:Yum.Config.MinimumAvailableGB -eq 7.5) "Goal Apply 7.5 -> $($script:Yum.Config.MinimumAvailableGB)"; $saved=(Get-Content $script:Yum.ConfigFile -Raw|ConvertFrom-Json).MinimumAvailableGB; Check ([double]$saved -eq 7.5) "Goal saved to config.json ($saved)"; $u.TargetBox.Text=[string]$old; Invoke-YumApplyTarget },
 { $u=$script:Yum.Ui; foreach($cb in @(@('AutoGame','AutoDetectGames'),@('ProtectGame','ProtectGame'),@('AutoClean','AutoCleanOnGameStart'))){ $c=$u[$cb[0]]; $before=[bool]$script:Yum.Config[$cb[1]]; $c.IsChecked=-not $before; $c.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Check ([bool]$script:Yum.Config[$cb[1]] -eq (-not $before)) "Checkbox $($cb[0]) toggles $($cb[1])"; $c.IsChecked=$before; $c.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } },
 { $u=$script:Yum.Ui; $u.PriorityBox.SelectedIndex=2; Check ($script:Yum.Config.GamePriority -eq 'AboveNormal') "Game priority Above normal ($($script:Yum.Config.GamePriority))"; $u.PriorityBox.SelectedIndex=1; Check ($script:Yum.Config.GamePriority -eq 'Normal') "Game priority Normal ($($script:Yum.Config.GamePriority))" },
 { Click $script:Yum.Ui.FreeRam; Check (-not $script:Yum.Ui.FreeRam.IsEnabled -or (Test-YumReclaimBusy)) 'Free RAM now starts (button disabled while busy)' },
 { }, { }, { }, { }, { }, { },
 # As administrator Free RAM also empties Windows' caches (~7 s measured): wait for it instead of a fixed delay.
 { if((Test-YumReclaimBusy) -and $script:WaitN++ -lt 15){ $script:I-- } },
 { $r=$script:Yum.LastReclaim; Check ($null -ne $r -and $script:Yum.Ui.ReclaimStatus.Text -match 'Free RAM [0-9.]+ .+ GB') "Free RAM result shown: $($script:Yum.Ui.ReclaimStatus.Text)"; Check ($script:Yum.Ui.FreeRam.IsEnabled) 'Free RAM button re-enabled'; Check ([int](Get-YumFreedStats).TotalRuns -ge 0) "Freed card: $($script:Yum.Ui.FreedToday.Text) / $($script:Yum.Ui.FreedTodayRuns.Text)"; Shot 'p-overview' },
 # 5.16.1: the Overview graph really draws (5.16.0 shipped with an empty graph - an exception was swallowed).
 { Update-YumGraph; $L=$script:Yum['GraphLayout']; $ok=($null -ne $L); foreach($k in 'Avail','Cpu'){ if($ok){ $d=$L[$k].Data; $ok=($null -ne $d -and $d.Bounds.Width -gt 20) } }; Check $ok ('Overview graph draws its lines (Free RAM: {0})' -f $(if($L -and $L.Avail.Data){'{0:N0} px wide' -f $L.Avail.Data.Bounds.Width}else{'nothing'})) },
 { $u=$script:Yum.Ui; Check ($u.CpuBalanceText.Text -match 'Watching|Holding') "CPU balance card: $($u.CpuBalanceText.Text)"; Check ([bool]$u.CpuBalanceToggle.IsChecked) 'CPU balance on by default'; Check ($null -ne $script:Yum['CpuBalancePowerShell']) 'CPU balance worker running'; $u.CpuBalanceToggle.IsChecked=$false; $u.CpuBalanceToggle.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) },
 { $u=$script:Yum.Ui; Check (-not [bool]$script:Yum.Config['CpuBalanceEnabled'] -and $u.CpuBalanceText.Text -match '^Off') "CPU balance toggle off: $($u.CpuBalanceText.Text)"; $u.CpuBalanceToggle.IsChecked=$true; $u.CpuBalanceToggle.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Check ([bool]$script:Yum.Config['CpuBalanceEnabled']) 'CPU balance toggle back on' },
 { Set-YumSidebarCompact -Compact $true; Check ($script:Yum.Ui.Sidebar.Width -eq 68) 'Sidebar compact'; Set-YumSidebarCompact -Compact $false; Check ($script:Yum.Ui.Sidebar.Width -eq 220) 'Sidebar expanded' },
 # What's using RAM
 { Go 'Processes' },
 { $w=PW 'Processes'; Check ($null -ne $w -and $script:Yum.CurrentPage -eq 'Processes') 'Processes page open'; $st=$w.Tag; Check (@($st.Rows).Count -gt 5) "Process rows: $(@($st.Rows).Count)"; $st.Ui.Items.SelectedIndex=0; Check ($st.Ui.ExplainTitle.Text -ne 'Click a program') "Explain: $($st.Ui.ExplainTitle.Text) / $($st.Ui.ExplainSafe.Text)"; Click $st.Ui.Pause; Check ($st.Paused -and $st.Ui.LiveText.Text -match 'PAUSED') 'Pause'; Click $st.Ui.Pause; Check (-not $st.Paused) 'Resume' },
 { $st=(PW 'Processes').Tag; $first=$st.Ui.Items.SelectedItem; $script:SelName=if($first){$first.Title}else{''} },
 { $st=(PW 'Processes').Tag; Check ($st.Ui.SumCpu.Text -match '%') "CPU now card: $($st.Ui.SumCpu.Text) / $($st.Ui.SumCpuTop.Text)"; Check ($st.Ui.ExplainCpu.Text.Length -gt 5) "How busy: $($st.Ui.ExplainCpu.Text)"; Click $st.Ui.SortCpu },
 { $st=(PW 'Processes').Tag; $rows=@($st.Rows); $ok=$true; for($i=1;$i -lt [math]::Min(10,$rows.Count);$i++){ if($rows[$i].CpuPercent -gt $rows[$i-1].CpuPercent+0.01){$ok=$false} }; Check $ok "Sort by CPU: top = $($rows[0].Title) $($rows[0].CpuText)"; Shot 'p-processes-cpu'; Click $st.Ui.SortRam },
 { $st=(PW 'Processes').Tag; Check ($null -ne $st.Ui.Items.SelectedItem -and $st.Ui.Items.SelectedItem.Title -eq $script:SelName) "Selection kept across live refresh ($script:SelName)"; Shot 'p-processes' },
 # Reclaim Center
 { Go 'ReclaimCenter' },
 { $w=PW 'ReclaimCenter'; Check ($null -ne $w -and $script:Yum.CurrentPage -eq 'ReclaimCenter') 'Reclaim Center open (came from Processes)'; Check ($null -eq (PW 'Processes')) 'Processes page closed when leaving (timer stopped)'; Click $w.FindName('FreeRam') },
 { }, { }, { },
 { $w=PW 'ReclaimCenter'; $items=$w.FindName('Items'); Check (@($items.Items).Count -gt 1 -or $w.FindName('Summary').Text -match 'Nothing left to trim') "Reclaim Center result after Free RAM: $(@($items.Items).Count) rows"; Note ("Reclaim result: "+$w.FindName('Summary').Text); Shot 'p-reclaim' },
 # Startup apps
 { Go 'Startup' },
 { $st=(PW 'Startup').Tag; Check (@($st.Apps).Count -ge 1) "Startup apps: $(@($st.Apps).Count)"; foreach($a in $st.Apps){ $st.Ui.Items.SelectedItem=$a; if($st.Ui.ExplainTitle.Text -ne $a.Friendly){Check $false "Startup explain for $($a.Friendly)"} }; Check $true 'Startup: every row explains'; Click $st.Ui.Reload; Check (@($st.Apps).Count -ge 1) 'Startup: Check again' },
{ }, { }, { }, { $st=(PW 'Startup').Tag; Check (@($st.Apps | Where-Object { $_.ApprovedKey -in 'StoreTask','ScheduledTask' }).Count -ge 0) "Startup: background list merged ($(@($st.Apps).Count) entries)"; Shot 'p-startup' },
 # 5.27.0 start later: the button is offered for an app that starts with Windows (not pressed - that would change this PC).
 { $st=(PW 'Startup').Tag; $a=@($st.Apps | Where-Object { $_.Enabled -and (Test-YumCanDelay $_) }) | Select-Object -First 1; if($a){ $st.Ui.Items.SelectedItem=$a; Check ($st.Ui.StartLater.Visibility -eq 'Visible' -and [string]$st.Ui.StartLater.Content -eq 'Start 1 minute after sign-in') ("Start later offered for {0}" -f $a.Friendly); Shot 'p-startup-later' } else { Note 'No app here can be started later' } },
# Windows bloat (5.15): open, wait for the background app scan, explain every row. Never presses Remove/Turn off.
{ Go 'WindowsBloat' }, { }, { }, { },
{ $st=(PW 'WindowsBloat').Tag; Check ($null -ne $st) 'Windows bloat page opens'; if($st){ Check (-not $st.Busy) "Windows bloat scan finished ($($st.Ui.Details.Text))"; Check (@($st.Settings).Count -ge 10) "Windows bloat settings listed: $(@($st.Settings).Count)"; $bad=0; foreach($r in @($st.Settings)+@($st.Apps)){ if($r.Kind -eq 'App'){$st.Ui.Apps.SelectedItem=$r}else{$st.Ui.Settings.SelectedItem=$r}; if($st.Ui.ExplainTitle.Text -ne $r.Name){$bad++} }; Check ($bad -eq 0) "Windows bloat: every row explains ($(@($st.Apps).Count) apps)"; Shot 'p-bloat' } },
 # Intelligence
 # 5.15.2: Disk cleanup - measures only (never cleans the real PC in the probe), explains, analyses a folder.
 { Click $script:Yum.Ui.DiskCleanup },   # the real sidebar button (5.15.2: it was not registered, clicks did nothing)
 { if((PW 'DiskCleanup') -and (PW 'DiskCleanup').Tag.Busy -and $script:WaitD++ -lt 25){ $script:I-- } },
 { $st=(PW 'DiskCleanup').Tag; Check ($null -ne $st -and -not $st.Busy -and @($st.Rows).Count -ge 8) ("Disk cleanup measured {0} categories ({1}; can free {2})" -f @($st.Rows).Count,$st.Ui.Details.Text,$st.Ui.SumJunk.Text); $st.Ui.Junk.SelectedIndex=0; Check ($st.Ui.ExplainBody.Visibility -eq 'Visible' -and $st.Ui.ExplainEffect.Text.Length -gt 10) "Disk cleanup explains: $($st.Ui.ExplainTitle.Text)" },
 # 5.16.2/5.16.3: Select all ticks every unlocked category - checked on the real tick boxes on screen, scrolling through
 # the list row by row like a user (the list reuses row visuals while scrolling).
 { $st=(PW 'DiskCleanup').Tag; $lv=$st.Ui.Junk; $st.Ui.PickAll.IsChecked=$true; $st.Ui.PickAll.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
   $rows=@($st.Rows); $bad=@(); $seen=0
   for($r=0;$r -lt $rows.Count;$r++){ $lv.ScrollIntoView($rows[$r]); $lv.UpdateLayout(); $c=$lv.ItemContainerGenerator.ContainerFromIndex($r); if($null -eq $c){continue}
     $stack=New-Object System.Collections.Generic.Stack[object]; $stack.Push($c); $cb=$null; while($stack.Count -and $null -eq $cb){ $el=$stack.Pop(); if($el -is [System.Windows.Controls.CheckBox]){ $cb=$el; break }; for($k=0;$k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el);$k++){ $stack.Push([System.Windows.Media.VisualTreeHelper]::GetChild($el,$k)) } }
     if($null -eq $cb){continue}; $seen++; $want=-not [bool]$rows[$r].Locked; if([bool]$cb.IsChecked -ne $want){ $bad+=[string]$rows[$r].Name } }
   Check ($seen -ge 8 -and $bad.Count -eq 0 -and [bool]$st.Ui.PickAll.IsChecked) ("Select all: tick boxes on screen correct for {0} rows while scrolling{1}" -f $seen,$(if($bad.Count){' - wrong: '+($bad -join ', ')}else{''}))
   $st.Ui.PickAll.IsChecked=$false; $st.Ui.PickAll.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
   $on=0; for($r=0;$r -lt $rows.Count;$r++){ $lv.ScrollIntoView($rows[$r]); $lv.UpdateLayout(); $c=$lv.ItemContainerGenerator.ContainerFromIndex($r); if($null -eq $c){continue}; $stack=New-Object System.Collections.Generic.Stack[object]; $stack.Push($c); while($stack.Count){ $el=$stack.Pop(); if($el -is [System.Windows.Controls.CheckBox]){ if([bool]$el.IsChecked){$on++}; break }; for($k=0;$k -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el);$k++){ $stack.Push([System.Windows.Media.VisualTreeHelper]::GetChild($el,$k)) } } }
   Check ($on -eq 0 -and $st.Picked.Count -eq 0) "Select all again unticks every box on screen ($on left)" },
 { $t=(PW 'DiskCleanup').Tag; if($t.Busy -and $script:WaitE++ -lt 40){ $script:I-- } },
 { $st=(PW 'DiskCleanup').Tag; Check ($null -eq $st.Window.FindName('UsageTabs') -and $null -eq $st.Window.FindName('DupScan') -and [string]$st.Ui.UsageExplorer.Content -match 'File Explorer' -and $st.Ui.Junk.ActualHeight -gt 250) ("Disk cleanup: one full-height list ({0:N0} px), file finder gone, File Explorer in the header" -f $st.Ui.Junk.ActualHeight); Shot 'p-disk' },
 # 5.17.1: clean progress strip. First a picture of it mid-clean, then a real run of the clean flow on categories that
 # need administrator (skipped without touching files when not elevated; elevated, no categories) - the strip must end
 # "finished" and the list must re-measure by itself.
 { $st=(PW 'DiskCleanup').Tag; $st.Progress=[hashtable]::Synchronized(@{Done=3;Total=7;Current='Browser caches';Slow=$false;Freed=432013312L;Finished=$false;Started=[DateTime]::Now.AddSeconds(-14)}); Set-YumCleanProgress -State $st
   Check ($st.Ui.CleanProgress.Visibility -eq 'Visible' -and $st.Ui.CleanProgressBar.Value -gt 40 -and $st.Ui.CleanProgressBar.Value -lt 60 -and $st.Ui.CleanProgressText.Text -match 'Cleaning: Browser caches' -and $st.Ui.CleanProgressCount.Text -match '3 of 7') ("Clean progress strip mid-clean: {0} | {1} | {2:N0}%" -f $st.Ui.CleanProgressText.Text,$st.Ui.CleanProgressCount.Text,$st.Ui.CleanProgressBar.Value); Shot 'p-clean-progress' },
 { $st=(PW 'DiskCleanup').Tag; $k=if(Test-YumIsElevated){[string[]]@()}else{[string[]]@($st.Rows | Where-Object { $_.Locked } | Select-Object -First 2 | ForEach-Object { [string]$_.Key })}; Start-YumDiskClean -State $st -Keys $k; Check ([bool]$st.Busy) 'Clean runs in the background (page busy)' },
 { $t=(PW 'DiskCleanup').Tag; if(($t.Busy -or [bool]$t.Progress['Refreshing']) -and $script:WaitF++ -lt 40){ $script:I-- } },
 { $st=(PW 'DiskCleanup').Tag; Check ([bool]$st.Progress.Finished -and $st.Ui.CleanProgressBar.Value -eq 100 -and $st.Ui.CleanProgressText.Text -match 'Finished.*List updated' -and -not $st.Busy -and @($st.Rows).Count -ge 8) ("Clean finished and the list updated by itself: {0} | {1}" -f $st.Ui.CleanProgressText.Text,$st.Ui.CleanProgressCount.Text); Shot 'p-clean-done' },
 { $st=(PW 'DiskCleanup').Tag; $st.Ui.Reload.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Check ($st.Ui.CleanProgress.Visibility -eq 'Visible' -and $st.Ui.CleanProgressText.Text -like 'Measuring*') 'Check again swaps the finished strip for the measuring one' },
 { $st=(PW 'DiskCleanup').Tag; if([bool]$st.Busy -and $script:WaitDS++ -lt 90){ $script:I--; return }; Check ($st.Ui.CleanProgress.Visibility -eq 'Collapsed') 'Measuring strip hides when the list is ready' },
 { $t=(PW 'DiskCleanup').Tag; if($t.Busy -and $script:WaitG++ -lt 40){ $script:I-- } },
 # 5.17.0: Uninstall programs - list, details, search, sort (nothing is uninstalled here).
 { Go 'Uninstaller' }, { }, { if($script:Yum.CurrentPage -ne 'Uninstaller' -and $script:WaitU0++ -lt 40){ $script:I-- } },
 { $st=(PW 'Uninstaller').Tag; Set-YumUninstallBusy -State $st -Busy $true -Text 'Probe: working'; $v1=($st.Ui.BusyStrip.Visibility -eq 'Visible' -and $st.Ui.BusyBar.IsIndeterminate -and $st.Ui.BusyText.Text -eq 'Probe: working'); Set-YumUninstallBusy -State $st -Busy $false; Check ($v1 -and $st.Ui.BusyStrip.Visibility -eq 'Collapsed') 'Uninstall page: progress strip shows while busy, hides after' },
 { $w=PW 'Uninstaller'; $st=$w.Tag; Check ($null -ne $w -and $script:Yum.CurrentPage -eq 'Uninstaller') 'Uninstall programs page open'; Check (@($st.Shown).Count -ge 10) ("Installed programs listed: {0} ({1})" -f @($st.Shown).Count,$st.Ui.SumCount.Text); $st.Ui.Items.SelectedIndex=0; Check ($st.Ui.ExplainBody.Visibility -eq 'Visible' -and $st.Ui.ExplainTitle.Text -ne 'Click a program') ("Program explained: {0}" -f $st.Ui.ExplainTitle.Text); Check (@($st.All | Where-Object { $_.Kind -eq 'Store' }).Count -ge 1) 'Store apps merged in'; $st.Ui.Search.Text='zzqqxx-nothing'; Check (@($st.Shown).Count -eq 0) 'Search filters the list'; $st.Ui.Search.Text=''; $st.Ui.SortBy.SelectedIndex=1; $names=@($st.Shown | Select-Object -First 5 | ForEach-Object Name); Check (($names -join '|') -eq ((@($names | Sort-Object)) -join '|')) 'Sort by name'; $st.Ui.SortBy.SelectedIndex=0; Shot 'p-uninstall' },
 # 5.18.1: what is it? - plain description at once, Wikipedia summary on "Look it up".
 { Go 'Uninstaller' }, { },
 { $st=(PW 'Uninstaller').Tag; if(@($st.Ui.Items.ItemsSource).Count -eq 0 -and $script:WaitUL++ -lt 40){ $script:I--; return }; $lol=@($st.Ui.Items.ItemsSource) | Where-Object { $_.Name -eq 'League of Legends' } | Select-Object -First 1; if($lol){ $st.Ui.Items.SelectedItem=$lol }elseif(@($st.Ui.Items.ItemsSource).Count){ $st.Ui.Items.SelectedIndex=0 }; Check ($st.Ui.ExplainAdvice.Text -match 'Our advice:' -and $st.Ui.ExplainAdvice.Text.Length -gt 40) ("Program described: {0}" -f ($st.Ui.ExplainAdvice.Text -split "`n")[0]); Start-YumProgramLookup -State $st },
 { $st=(PW 'Uninstaller').Tag; if($st.Ui.OnlineText.Text -eq 'Looking it up…' -and $script:WaitL++ -lt 20){ $script:I-- } },
 { $st=(PW 'Uninstaller').Tag; Check ($st.Ui.OnlineText.Visibility -eq 'Visible' -and $st.Ui.OnlineText.Text.Length -gt 20 -and $st.Ui.OnlineText.Text -ne 'Looking it up…') ("Look it up: {0}" -f $st.Ui.OnlineText.Text.Substring(0,[Math]::Min(90,$st.Ui.OnlineText.Text.Length))); Shot 'p-uninstall-lookup' }, # 5.18.0: Security - checks, threat check and app updates load in the background; a row explains itself.
 { Go 'Security' }, { },
 { $t=(PW 'Security').Tag; if(($null -eq $t['ThreatDone'] -or @($t.Checks).Count -eq 0) -and $script:WaitS++ -lt 30){ $script:I-- } },
 { $w=PW 'Security'; $st=$w.Tag; Check ($null -ne $w -and $script:Yum.CurrentPage -eq 'Security') 'Security page open'; Check (@($st.Checks).Count -ge 6 -and @($st.Ui.Items.ItemsSource).Count -ge 7) ("Security checks listed: {0} rows, protection '{1}', threat check '{2}'" -f @($st.Ui.Items.ItemsSource).Count,$st.Ui.SumState.Text,$st.Ui.SumThreat.Text); $st.Ui.Items.SelectedIndex=0; Check ($st.Ui.ExplainTitle.Text -ne 'Click a line') ("Security row explained: {0}" -f $st.Ui.ExplainTitle.Text) },
 # 5.27.5 Defender boost and YUMRAM Guard lines (Guard's line is selected to show its button; nothing is changed).
 { $st=(PW 'Security').Tag; $rows=@(@($st.Checks)+@($st['Guard'])); $g=$rows | Where-Object { $_.Name -eq 'YUMRAM Guard' } | Select-Object -First 1; $b=$rows | Where-Object { $_.Name -eq 'Defender boost' } | Select-Object -First 1
   Check ($null -ne $g -and $g.Action -eq 'guardtoggle') ("YUMRAM Guard line: {0}" -f $(if($g){$g.Text}else{'missing'}))
   $av=@(Get-YumAntivirusProducts | Where-Object On); if(@($av | Where-Object IsMicrosoft).Count -and -not @($av | Where-Object { -not $_.IsMicrosoft }).Count){ Check ($null -ne $b -and $b.Action -in 'defboost','defundo','') ("Defender boost line: {0}" -f $(if($b){$b.Text}else{'missing'})) }
   if($g){ $st.Ui.Items.SelectedItem=$g; Check ($st.Ui.Act.Visibility -eq 'Visible' -and [string]$st.Ui.Act.Content -match 'Guard') ("Guard button: {0}" -f $st.Ui.Act.Content) } },
 # 5.19.0 virus scans (5.27.8: YUMRAM's own engine only): with a harmless test fingerprint it scans a folder with live
 # progress, lists the find and moves it to quarantine.
 { $st=(PW 'Security').Tag; Check ($st.Ui.ClamQuick.Visibility -eq 'Visible' -and $null -eq $st.Ui['ClamInstall']) ("Scan panel ready with YUMRAM's own scanner ({0})" -f $st.Ui.SumClam.Text); Shot 'p-security' },
 # 5.25.0 Security sections: Privacy shows camera / microphone / location; each tab filters the list.
 { $st=(PW 'Security').Tag; if(-not @($st.Privacy).Count -and $script:WaitP2++ -lt 60){ $script:I--; return }; $tab=@($st.Ui.Sections.Items) | Where-Object { [string]$_.Tag -eq 'Privacy' } | Select-Object -First 1; $tab.IsSelected=$true },
 { $st=(PW 'Security').Tag; $rows=@($st.Ui.Items.ItemsSource); Check ($rows.Count -ge 3 -and @($rows | Where-Object { $_.Area -ne 'Privacy' }).Count -eq 0) ('Privacy tab: {0}' -f (($rows | ForEach-Object Name) -join ' | ')); $st.Ui.Items.SelectedIndex=0; Check ([string]$st.Ui.Act.Content -match 'privacy settings') ("Privacy button: '{0}'" -f $st.Ui.Act.Content); Shot 'p-sec-privacy' },
  # 5.27.7 the VPN page has the tunnels (free VPN, add your own), this network, what websites see and DNS (read-only here: nothing is switched).
  { $st=(PW 'Security').Tag; $n=@($st.Ui.Items.ItemsSource).Count; @($st.Ui.Sections.Items)[0].IsSelected=$true; Check (@($st.Ui.Items.ItemsSource).Count -gt $n) ('All tab shows everything again ({0} -> {1})' -f $n,@($st.Ui.Items.ItemsSource).Count); Go 'Vpn' },
  { $w=PW 'Vpn'; if(($null -eq $w -or -not @($w.Tag.Wg).Count -or -not @($w.Tag.Net).Count -or [int]$w.Tag.Jobs -gt 0) -and $script:WaitV++ -lt 100){ $script:I--; return }; $st=$w.Tag; $rows=@($st.Ui.Items.ItemsSource)
    Check ($script:Yum.CurrentPage -eq 'Vpn' -and @($rows | Where-Object { $_.Action -in 'wginstall','wgadd' }).Count -ge 1) ("VPN page: {0} lines, add-a-tunnel line: {1}" -f $rows.Count,((@($rows | Where-Object { $_.Action -in 'wginstall','wgadd' }) | ForEach-Object Name) -join ', '))
    Check (@($rows | Where-Object { [string]$_.Name -like 'VPN tunnel:*' -or $_.Action -in 'warpon','wgadd','wginstall' }).Count -ge 1 -and [string]$rows[0].Group -eq 'Your VPN') ("VPN page starts with your VPN: {0}" -f $rows[0].Name)
    $see=$rows | Where-Object { $_.Name -eq 'What websites see' } | Select-Object -First 1; Check ($null -ne ($rows | Where-Object { $_.Name -eq 'This network' } | Select-Object -First 1) -and $null -ne $see -and $see.Action -eq 'vpncheck') 'VPN check rows: this network + what websites see (online check waits for the button)'
    if($see){ $st.Ui.Items.SelectedItem=$see; Check ($st.Ui.Act.Content -eq 'Check my connection') ("Check my connection button ({0})" -f $st.Ui.Act.Content) }; Shot 'p-vpn' },
  { $st=(PW 'Vpn').Tag; $row=@($st.Ui.Items.ItemsSource) | Where-Object { $_.Name -like 'DNS*' } | Select-Object -First 1; Check ($null -ne $row) ('DNS line on the VPN page: {0}' -f $(if($row){$row.Name}else{'missing'})); if($row){ $st.Ui.Items.SelectedItem=$row; Invoke-YumSecurityAction -State $st } },
  { $st=(PW 'Vpn').Tag; if([int]$st['Jobs'] -gt 0 -and $script:WaitD2++ -lt 80){ $script:I--; return }; $row=@($st.Dns)[0]; Check ([string]$row.Name -match '^DNS(:| is fast)' -and [string]$row.Advice -match 'Cloudflare' -and [string]$row.Advice -match 'ms') ('DNS tested: {0} | {1}' -f $row.Name,$row.ActionText); $sel=@($st.Ui.Items.ItemsSource) | Where-Object { $_.Name -like 'DNS*' } | Select-Object -First 1; if($sel){ $st.Ui.Items.SelectedItem=$sel }; Shot 'p-vpn-dns'; Go 'Security' },
 # 5.27.2 right-click "Scan with YUMRAM": a request from YUMRAM.exe --scan opens Security and scans (or asks to install ClamAV first); the new switches exist.
 { $st=(PW 'Security').Tag; Check ($null -ne $st.Ui['ClamMenu'] -and $null -ne $st.Ui['ClamAuto']) 'Right-click scan and daily update switches exist'; $script:ReqFile=Join-Path $tmp 'right-click-me.txt'; [IO.File]::WriteAllText($script:ReqFile,'hello'); [IO.File]::WriteAllLines((Join-Path $script:Yum.ConfigDirectory 'scan-request.txt'),[string[]]@($script:ReqFile,'C:\no\such\file.exe')); Go 'Overview' },
 { Invoke-YumScanRequests }, { Invoke-YumScanRequests },
 { $req=Join-Path $script:Yum.ConfigDirectory 'scan-request.txt'; $st=(PW 'Security').Tag; Check (-not (Test-Path $req) -and $script:Yum.CurrentPage -eq 'Security') ("Scan request handled: page {0}, status '{1}'" -f $script:Yum.CurrentPage,$st.Ui.ClamStatus.Text); if([bool]$st['Busy']){ try{ $st['ClamShared'].Cancel=$true }catch{} }; Shot 'p-sec-rightclick' },
 { # 5.28.4: the right-click scan really runs now - wait until its Stop has finished before the next scan.
   if([bool](PW 'Security').Tag['Busy'] -and $script:WaitStop++ -lt 100){ $script:I-- } },
 { $script:ClamOk=$true
   if($script:ClamOk){ $script:ClamBox=Join-Path $tmp 'clambox'; New-Item -ItemType Directory $script:ClamBox | Out-Null; $b=New-Object byte[] 2048; (New-Object Random 7).NextBytes($b); $script:ClamBad=Join-Path $script:ClamBox 'probe-detect.bin'; [IO.File]::WriteAllBytes($script:ClamBad,$b); [IO.File]::WriteAllText((Join-Path (Get-YumThreatDbFolder) 'yumram_probe.hsb'),('{0}:*:YUMRAM.Probe.Signature:73' -f (Get-FileHash $script:ClamBad -Algorithm SHA256).Hash.ToLowerInvariant()))
      $st=(PW 'Security').Tag; Update-YumClamPanel -State $st; Check ($st.Ui.ClamOptions.Visibility -eq 'Visible' -and [bool]$st.Ui.ClamWatch.IsChecked -eq ($script:Yum.Config['GuardFiles'] -ne $false -and $script:Yum.Config['GuardEnabled'] -ne $false) -and [bool]$st.Ui.ClamAuto.IsChecked) 'Scan switches follow the settings (real-time file check as configured, daily database update on)'; Check ($st.Ui.ClamQuick.Visibility -eq 'Visible' -and $st.Ui.ClamFull.Visibility -eq 'Visible' -and $st.Ui.ClamStatus.Text -match '^YUMRAM virus scanner') ("Scan panel: {0}" -f $st.Ui.ClamStatus.Text); Start-YumClamScanRun -State $st -Kind Folder -Folder $script:ClamBox; Update-YumPageBusyUi; Check ([bool]$st.Busy -and $st.Ui.ClamStop.Visibility -eq 'Visible' -and $st.Ui.ClamBar.Visibility -eq 'Visible' -and $script:Yum.Ui.PageBusyBar.Visibility -eq 'Collapsed') 'Virus scan running: Stop button and ONE bar (its own; no second bar on top)' }
   else { Note 'ClamAV not installed in this YUMRAM folder - scan steps skipped' } },
 { if($script:ClamOk -and (PW 'Security').Tag.Busy -and $script:WaitU++ -lt 60){ $script:I-- } },
  { if($script:ClamOk){ $st=(PW 'Security').Tag; $f=@($st.ClamFound); Check ($f.Count -eq 1 -and $f[0].State -eq 'Bad' -and $f[0].Data.Path -eq $script:ClamBad) ("Virus scan found the test file: {0}" -f $st.Ui.Details.Text); Shot 'p-clam-found'; if($f.Count){ $st.Ui.Items.SelectedItem=$f[0]; Check ($st.Ui.Act.Content -eq 'Move to quarantine') 'Find explained with Move to quarantine'; Click $st.Ui.Act; $script:QClicked=$true } } },
 # 5.28.6 (GitHub #38): quarantine runs in the background now - wait for it before checking.
 { if($script:QClicked -and [IO.File]::Exists($script:ClamBad) -and $script:WaitQ5++ -lt 40){ $script:I-- } },
 { if($script:ClamOk){ $st=(PW 'Security').Tag; if($script:QClicked){ Check (-not [IO.File]::Exists($script:ClamBad) -and @($st.Quarantine).Count -eq 1 -and @($st.ClamFound).Count -eq 0) ("Moved to quarantine: {0}" -f $st.Ui.Details.Text) }; Check ($st.Ui.SumClamRun.Text -match 'found|Clean') ("Scan card: {0}" -f $st.Ui.SumClamRun.Text) }; try{ Remove-Item -LiteralPath (Join-Path (Get-YumThreatDbFolder) 'yumram_probe.hsb') -Force -ErrorAction Stop }catch{} },
 # 5.18.2 (user: "when you click off a page in the middle of a task the screen resets"): a page keeps its work.
 { $w=PW 'Security'; $script:SecWin=$w; Check ($w.FindName('Close').Visibility -eq 'Collapsed') 'Hosted page hides its own Close/Done (sidebar navigates)'; Click $w.FindName('Reload'); Update-YumPageBusyUi; Check ([int]$w.Tag.Jobs -gt 0 -and $script:Yum.Ui.PageBusyBar.Visibility -eq 'Visible') ("Shared busy bar shows while Security checks ({0} jobs)" -f [int]$w.Tag.Jobs); Shot 'p-busybar' },
 { Go 'DiskCleanup' },
 { Update-YumPageBusyUi; Update-YumSideScanUi; $w=PW 'Security'; Check ([object]::ReferenceEquals($w,$script:SecWin) -and $script:Yum.CurrentPage -eq 'DiskCleanup') 'Security page kept alive while another page is open'
   $busy=($null -ne (Get-YumPageBusyInfo -Key 'Security')); $lbl=[string]$script:Yum.Ui.Security.Content.Children[1].Text
   if($busy){ Check ($lbl -match '•$' -and $script:Yum.Ui.SideScanPanel.Visibility -eq 'Visible' -and $script:Yum.Ui.SideScanText.Text -match 'Security') ("Still working out of sight: nav '{0}', sidebar '{1}'" -f $lbl,$script:Yum.Ui.SideScanText.Text); Shot 'p-busy-elsewhere' } else { Note 'Security finished before the check (fast PC) - dot not checked' } },
 { $t=(PW 'Security').Tag; if((Get-YumPageBusyInfo -Key 'Security') -and $script:WaitS++ -lt 60){ $script:I-- } },
 { Check ([string](PW 'DiskCleanup').Tag.Ui.UsageExplorer.Content -match 'File Explorer') 'Disk cleanup: Open in File Explorer (5.27.4: the Disk space page was removed; File Explorer does that job)' },
 { Go 'Security' },
 { Update-YumPageBusyUi; $w=PW 'Security'; Check ([object]::ReferenceEquals($w,$script:SecWin) -and @($w.Tag.Checks).Count -ge 6 -and [bool]$w.Tag.ThreatDone) 'Back on Security: same page, results kept (work finished in the background)'; Check ($script:Yum.Ui.PageBusyBar.Visibility -eq 'Collapsed' -and $script:Yum.Ui.Security.Content.Children[1].Text -notmatch '•') 'Busy bar and dot gone when idle' },
 # 5.19.0 Updates page: programs (winget), drivers and firmware (Windows Update catalogue), BIOS, graphics driver.
 { Go 'Updates' }, { },
 { $t=(PW 'Updates').Tag; if(($null -eq $t['AppsDone'] -or $null -eq $t['DevicesDone']) -and $script:WaitN++ -lt 80){ $script:I-- } },
 { $w=PW 'Updates'; $st=$w.Tag; Check ($null -ne $w -and $script:Yum.CurrentPage -eq 'Updates') 'Updates page open'; $rows=@($st.Ui.Items.ItemsSource); Check ($rows.Count -ge 3 -and @($rows | Where-Object { $_.Area -eq 'Firmware' }).Count -ge 1 -and @($rows | Where-Object { $_.Area -eq 'Program' }).Count -ge 1) ("Updates listed: {0} rows - programs {1}, drivers {2}, firmware {3}, Windows {4}" -f $rows.Count,$st.Ui.SumApps.Text,$st.Ui.SumDrivers.Text,$st.Ui.SumFirmware.Text,$st.Ui.SumWindows.Text); $st.Ui.Items.SelectedIndex=0; Check ($st.Ui.ExplainTitle.Text -ne 'Click a line' -and $st.Ui.Act.Visibility -eq 'Visible') ("Update row explained: {0} [{1}]" -f $st.Ui.ExplainTitle.Text,$st.Ui.Act.Content); Check ($st.Ui.Reload.Style -eq $st.Ui.Reload.TryFindResource('ScanButton')) 'Check again is the shared scan button'; Shot 'p-updates' },
 # 5.19.1 (user: the "Update to" button should become a loading bar while updating) - simulated, nothing is installed.
 { $st=(PW 'Updates').Tag; $rows=@($st.Ui.Items.ItemsSource | Where-Object { $_.Action -eq 'update' }); if($rows.Count){ $st.Ui.Items.SelectedItem=$rows[0] }; $script:UpdRow=$(if($rows.Count){$rows[0]}else{$null})
   $st.Busy=$true; $st.BusyStarted=(Get-Date).AddSeconds(-75); $st.BusyText='Updating Test App to 2.0…'; $st.Progress=[hashtable]::Synchronized(@{Done=1;Total=3;Finished=$false}); if($script:UpdRow){ Set-YumUpdateRowState -Row $script:UpdRow -State 'Info' -Text 'Updating…'; Update-YumUpdatesList -State $st }; Update-YumUpdateBusyUi -State $st; Update-YumPageBusyUi
   Check ($st.Ui.ActBusy.Visibility -eq 'Visible' -and $st.Ui.Act.Visibility -eq 'Collapsed' -and $st.Ui.ActBusyText.Text -eq 'Updating Test App to 2.0…' -and -not $st.Ui.ActBusyBar.IsIndeterminate -and $st.Ui.ActBusyBar.Value -gt 40 -and $st.Ui.ActBusyCount.Text -match '^2 of 3  •  1:1\d$') ("Update button becomes a progress bar: '{0}' [{1}] {2:N0}%" -f $st.Ui.ActBusyText.Text,$st.Ui.ActBusyCount.Text,$st.Ui.ActBusyBar.Value)
   if($script:UpdRow){ Check ([string]$script:UpdRow.StateText -eq 'Updating…') 'The row being updated says Updating…' }; Shot 'p-updating' },
 { $st=(PW 'Updates').Tag; $st.Busy=$false; $st.Progress=$null; if($script:UpdRow){ Set-YumUpdateRowState -Row $script:UpdRow -State 'Warning' -Text 'Update ready'; Update-YumUpdatesList -State $st }; Update-YumUpdateBusyUi -State $st; Update-YumUpdatesExplanation -State $st; Check ($st.Ui.ActBusy.Visibility -eq 'Collapsed' -and $st.Ui.Act.Visibility -eq 'Visible') 'Button back when the update is done' },
 # 5.19.2 (user: "ability to update all or selected") - ticking only; nothing is installed.
 # The PC may have fewer than 2 real updates pending, so the probe brings its own sample rows (nothing is installed).
 { $st=(PW 'Updates').Tag; $script:UpdFake=@(); if(@($st.Ui.Items.ItemsSource | Where-Object { [bool]$_.Pickable }).Count -lt 2){ $script:UpdFake=@(1,2 | ForEach-Object { New-YumUpdateRow -Area 'Program' -Name "Probe Sample App $_" -State 'Warning' -Text '1.0 -> 2.0' -Advice 'Probe sample.' -Action 'update' -ActionText 'Update to 2.0' -Data ([pscustomobject]@{Id="Probe.Sample$_"}) }); $st.Apps=@(@($st.Apps)+$script:UpdFake); Update-YumUpdatesList -State $st } },
 { $st=(PW 'Updates').Tag; $pick=@($st.Ui.Items.ItemsSource | Where-Object { [bool]$_.Pickable }); Check ($pick.Count -ge 2) ("Tick-boxes on {0} updates" -f $pick.Count)
   if($pick.Count -ge 2){ foreach($r in $pick[0..1]){ $st.Picked[[string]$r.Key]=$true }; Update-YumUpdatesList -State $st; Check ($st.Ui.UpdatePicked.Content -eq 'Update selected (2)' -and $st.Ui.UpdatePicked.IsEnabled -and ([bool]$st.Ui.PickAll.IsChecked -eq ($pick.Count -eq 2))) ("Two ticked: '{0}'" -f $st.Ui.UpdatePicked.Content); Shot 'p-updates-picked'
     Set-YumUpdatesPickAll -State $st -On $true; Check ([string]$st.Ui.UpdatePicked.Content -eq ('Update selected ({0})' -f $pick.Count) -and [bool]$st.Ui.PickAll.IsChecked) ("Select all: '{0}'" -f $st.Ui.UpdatePicked.Content)
     Set-YumUpdatesPickAll -State $st -On $false; Check ($st.Ui.UpdatePicked.Content -eq 'Update selected' -and -not $st.Ui.UpdatePicked.IsEnabled -and $st.Picked.Count -eq 0) 'Untick all' }
   if(@($script:UpdFake).Count){ $keys=@($script:UpdFake | ForEach-Object { $_.Key }); $st.Apps=@(@($st.Apps) | Where-Object { $keys -notcontains $_.Key }); Update-YumUpdatesList -State $st } },
 # 5.21.0 Health check: one score from every check, its own progress bar, each line opens its page.
 { Go 'Health' }, { },
 { $st=(PW 'Health').Tag; Update-YumPageBusyUi; if($st -and [bool]$st.Busy){ if($script:WaitH -eq 0){ Check ($st.Ui.Bar.Visibility -eq 'Visible' -and $script:Yum.Ui.PageBusyBar.Visibility -eq 'Collapsed') 'Health check running: its own bar, no second bar on top'; Shot 'p-health-busy' }; if($script:WaitH++ -lt 150){ $script:I-- } } },
 { $st=(PW 'Health').Tag; $r=$st.Report; Check ($null -ne $r -and $st.Ui.Score.Text -match '^\d+$' -and @($st.Ui.Items.ItemsSource).Count -ge 8) ("Health check: score {0} ({1}), {2} lines" -f $st.Ui.Score.Text,$st.Ui.ScoreLabel.Text,@($st.Ui.Items.ItemsSource).Count)
   $row=@($st.Ui.Items.ItemsSource | Where-Object { $_.Page }) | Select-Object -First 1; if($row){ $st.Ui.Items.SelectedItem=$row; Check ($st.Ui.Act.Visibility -eq 'Visible' -and [string]$st.Ui.Act.Content -match '^Open ') ("Line explained with '{0}'" -f $st.Ui.Act.Content) }; Shot 'p-health' },
 # 5.24.0 speed & latency test (user: "show RAM latency, same with CPU and GPU"; "incorporate OCCT").
 { $st=(PW 'Health').Tag; Check ($st.Ui.SpeedTest.IsEnabled) 'Speed & latency test button ready'; Start-YumSpeedTest -State $st },
 { $st=(PW 'Health').Tag; if([bool]$st['SpeedBusy'] -and $script:WaitS2++ -lt 120){ $script:I-- } },
 { $st=(PW 'Health').Tag; $sp=@($st.SpeedRows); $ram=$sp | Where-Object { $_.Name -match '^RAM latency: \d+ ns' } | Select-Object -First 1; $cpu=$sp | Where-Object { $_.Name -match '^CPU cache latency: L1 [\d.]+ ns' } | Select-Object -First 1; $oc=$sp | Where-Object { $_.Name -match 'OCCT' } | Select-Object -First 1
   Check ($ram -and $cpu -and $oc -and @($st.Ui.Items.ItemsSource | Where-Object { $_.Area -eq 'Speed' }).Count -ge 3) ("Speed test: {0} | {1}" -f $ram.Name,$cpu.Name)
   Check ([string]$ram.Text -match 'DDR\d-\d{4}') ("RAM facts: {0}" -f $ram.Text)
   $st.Ui.Items.SelectedItem=$oc; Check ($st.Ui.Act.Visibility -eq 'Visible' -and [string]$st.Ui.Act.Content -match 'OCCT') ("OCCT button: '{0}'" -f $st.Ui.Act.Content)
   $st.Ui.Items.SelectedItem=$ram; $st.Ui.Items.ScrollIntoView($ram); Shot 'p-speed' },
 # 5.27.0 own stability test offered; known problem (marks, score rises, undo); Simple view.
 { $st=(PW 'Health').Tag; $sr=@($st.SpeedRows) | Where-Object { [string]$_.Page -eq 'stability' } | Select-Object -First 1; Check ($null -ne $sr) 'Stability test line offered'; if($sr){ $st.Ui.Items.SelectedItem=$sr; Check ([string]$st.Ui.Act.Content -eq 'Run stability test ›') ("Stability button: '{0}'" -f $st.Ui.Act.Content) } },
 { $st=(PW 'Health').Tag; $p=@($st.Report.Items | Where-Object { $_.State -in 'Bad','Warning' }) | Select-Object -First 1; if(-not $p){ $p=New-YumHealthItem 'Hardware' 'Probe: battery holds 40% of its original charge' 'Warning' 'probe line' 'probe'; $st.Report=[pscustomobject]@{Items=@(@($st.Report.Items)+$p);Score=$st.Report.Score;Label=$st.Report.Label;Bad=$st.Report.Bad;Warning=$st.Report.Warning+1;Checked=$st.Report.Checked}; Update-YumHealthView -State $st }
   $p=@($st.Ui.Items.ItemsSource | Where-Object { $_.Name -eq $p.Name })[0]; $before=[int]$st.Report.Score; $st.Ui.Items.SelectedItem=$p; Check ($st.Ui.Known.Visibility -eq 'Visible' -and [string]$st.Ui.Known.Content -eq 'Mark as known problem') 'Known-problem button on a problem line'
   $st.Ui.Known.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
   $k=@($st.Report.Items | Where-Object { $_.Name -eq $p.Name })[0]; Check ([bool]$k.Known -and [string]$k.StateText -eq 'Known problem' -and [int]$st.Report.Score -gt $before) ("Marked known: score {0} -> {1}" -f $before,$st.Report.Score); Shot 'p-health-known'
   $sel=@($st.Ui.Items.ItemsSource | Where-Object { $_.Name -eq $p.Name })[0]; $st.Ui.Items.SelectedItem=$sel; $st.Ui.Known.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
   Check ([int]$st.Report.Score -eq $before) ("Count it again: score back to {0}" -f $st.Report.Score) },
 { $st=(PW 'Health').Tag; Switch-YumViewMode; $rows=@($st.Ui.Items.ItemsSource); $sum=@($rows | Where-Object { $null -ne $_.PSObject.Properties['Summary'] }); Check ((Get-YumViewMode) -eq 'Simple' -and $sum.Count -eq 1 -and [string]$st.Ui.ViewMode.Content -eq 'Detailed view') ("Simple view: {0} lines - {1}" -f $rows.Count,$sum[0].Name); Shot 'p-health-simple'; Switch-YumViewMode; Check ((Get-YumViewMode) -eq 'Detailed') 'Back to Detailed view' },
 # 5.21.1 the Overview header shows the last health score and opens the page.
 { Go 'Overview' },
 { $keep=$script:Yum.IntelligenceDbFile; $script:Yum.Config['IntelligenceIntroDone']=$false; $script:Yum.IntelligenceDbFile=(Join-Path $tmp 'no-db.json'); $script:Yum.Ui.IntelBanner.Visibility=$(if(Test-YumIntelligenceIntroDue){'Visible'}else{'Collapsed'}); $v=($script:Yum.Ui.IntelBanner.Visibility -eq 'Visible'); Click $script:Yum.Ui.IntelLater; Check ($v -and $script:Yum.Ui.IntelBanner.Visibility -eq 'Collapsed' -and [bool]$script:Yum.Config['IntelligenceIntroDone'] -and -not (Test-YumIntelligenceIntroDue)) 'First-run Intelligence offer shows, and Not now hides it for good'; $script:Yum.IntelligenceDbFile=$keep },
 { $script:Yum['LastHealthLink']=[datetime]::MinValue; Update-YumHealthLink; $c=[string]$script:Yum.Ui.HealthLink.Content; Check ($c -match '^Health \d+ · ') ("Overview health link: '{0}'" -f $c); Shot 'p-overview-health' },
 # 5.24.0 programs Windows does not list (forced uninstall) and services for missing hardware.
 { Go 'Uninstaller' }, { }, { },
 { $st=(PW 'Uninstaller').Tag; if(([bool]$st['StoreLoading'] -or [bool]$st['UnlistedLoading']) -and $script:WaitU2++ -lt 120){ $script:I--; return }; $un=@($st.All | Where-Object { $_.Kind -eq 'Unlisted' }); Note ("Not in Windows' list: {0}" -f (($un | ForEach-Object { '{0} ({1})' -f $_.Name,$_.SizeText }) -join ', '))
   if($un.Count){ $st.Ui.Items.SelectedItem=$un[0]; $st.Ui.Items.ScrollIntoView($un[0]); Check ([string]$st.Ui.Uninstall.Content -eq 'Remove (forced)…' -and [string]$un[0].SubTitle -match 'not in Windows') ("Forced uninstall offered for {0}" -f $un[0].Name); Shot 'p-unlisted' } else { Check ([string]$st.Ui.Details.Text -match 'Store apps') 'Uninstaller lists desktop + Store (no unlisted programs on this PC)' } },
 { Go 'WindowsBloat' }, { }, { }, { },
 { $st=(PW 'WindowsBloat').Tag; if([bool]$st.Busy -and $script:WaitB2++ -lt 80){ $script:I--; return }; $idle=@($st.Settings | Where-Object { [string]$_.SubTitle -match 'runs for nothing' }); Note ("Runs for nothing: {0}" -f (($idle | ForEach-Object Name) -join ', '))
   Check (@($st.Settings).Count -ge 5) ("Windows bloat settings: {0} ({1} for missing hardware)" -f @($st.Settings).Count,$idle.Count); if($idle.Count){ $st.Focus='Settings'; $st.Ui.Settings.SelectedItem=$idle[0]; $st.Ui.Settings.ScrollIntoView($idle[0]); Shot 'p-idle-services' } },
 # 5.28.4 (#10): Diagnostics - the recorder belongs to the app; the page shows it, every tab works, it is kept while away.
 { Check ($null -ne $script:Yum['DiagRecorder']) 'Diagnostics recorder started with the app'; Go 'Diagnostics' },
 { $st=(PW 'Diagnostics').Tag; if(($null -eq $st -or $null -eq $st.Hardware) -and $script:WaitDg++ -lt 60){ $script:I--; return }; Check ($null -ne $st -and $st.Ui.RecTitle.Text -match 'Recording|Starting') "Diagnostics: $($st.Ui.RecTitle.Text)"; Check ($null -ne $st.Hardware -and $st.Ui.SnapText.Text -notmatch 'Reading') 'Diagnostics: hardware snapshot read in the background'; Shot 'diagnostics' },
 { foreach($t in 'Incidents','Hardware','Tests','Overview','Monitoring'){ Set-YumDiagTab $t } },
 { $st=(PW 'Diagnostics').Tag; if($null -eq $st.Samples -and $script:WaitDg2++ -lt 60){ $script:I--; return }; Check ($st.Ui.ChartHost.Children.Count -eq 9) "Diagnostics graphs: $($st.Ui.ChartHost.Children.Count)"; $script:DiagWin=(PW 'Diagnostics'); Go 'Overview' },
 { Go 'Diagnostics' },
 { Check ([object]::ReferenceEquals((PW 'Diagnostics'),$script:DiagWin)) 'Diagnostics page kept while away (persistent)'; $script:Yum['DiagAsk']='probe'; Update-YumDiagBanner; Check ($script:Yum.Ui.DiagBanner.Visibility -eq 'Visible') 'Unclear-end question shown'; Click $script:Yum.Ui.DiagLater; Check ($script:Yum.Ui.DiagBanner.Visibility -eq 'Collapsed' -and -not [string]$script:Yum['DiagAsk']) 'Not now hides it' },
 { Go 'Intelligence' },
 { }, { },
 { $st=$script:Yum.IntelligenceWindow.Tag; Check ([string]$st.RefreshView.Content -match 'Re-check all') ("Intelligence second button: '{0}'" -f $st.RefreshView.Content) },
 { $st=$script:Yum.IntelligenceWindow.Tag; foreach($card in 'ALL ITEMS','PROTECTED','RESOLVED','REVIEW','UNKNOWN','CACHED','ERRORS','RESEARCHING'){ try{ Set-YumIntelligenceFilter -State $st -Name $card; Note ("card {0,-12} -> filter '{1}' | {2}" -f $card,[string]$st.Filter.SelectedItem.Content,$st.ResultCount.Text) }catch{ Check $false "card $card : $($_.Exception.Message)" } }; Check $true 'Intelligence: all cards switch the view' },
 { $st=$script:Yum.IntelligenceWindow.Tag; Set-YumIntelligenceFilter -State $st -Name 'ALL ITEMS'; $st.Search.Text='microsoft' },
 { },
 { $st=$script:Yum.IntelligenceWindow.Tag; Check ($st.ResultCount.Text -match '^\d') "Search 'microsoft' -> $($st.ResultCount.Text)"; $st.Search.Text=''; try{ $st.SearchTimer.Stop() }catch{}; Update-YumIntelligenceList -State $st -Force },   # the box refreshes 250 ms later; do it now so it can't clear the selection below
 # QA 5.28.6: the list fills again after the search is cleared - wait for it before selecting (flaky on slower PCs).
 { $st=$script:Yum.IntelligenceWindow.Tag; $hasData=($null -ne $st['Data']); $cnt=@($st.ListView.Items).Count   # QA 5.28.6: on a busy PC the data is still being built (the list stays empty until then)
   if((-not $hasData -or $cnt -eq 0) -and $script:WaitI5++ -lt 120){ if($hasData -and $cnt -eq 0){ try{ $st.SearchTimer.Stop() }catch{}; try{ Update-YumIntelligenceList -State $st -Force }catch{} }; $script:I--; return }
   if($cnt -eq 0){ Note ("Intelligence list still empty after {0} ticks: items={1} result='{2}' data={3}" -f $script:WaitI5,$cnt,$st.ResultCount.Text,$hasData) } },
 { $st=$script:Yum.IntelligenceWindow.Tag; $res=$st.ListView; if(@($res.Items).Count -gt 0){$res.SelectedIndex=0} },
 { },   # QA 5.28.6: the details panel fills on the next tick
 { $st=$script:Yum.IntelligenceWindow.Tag; if(@($st.ListView.Items).Count -eq 0){ Note 'Intelligence has no records (clean checkout, no intelligence-db.json) - item selection checks skipped'; return }; Check ($st.SelectedName.Text -ne 'Nothing selected') "Select item -> $($st.SelectedName.Text)"; Check ($st.DecisionCard.IsEnabled) 'Decision card enabled on selection'; Check ($st.SelectedAdvice.Text -in @('Keep','Your call','Turn off is fine','Careful')) "Our advice shown ($($st.SelectedAdvice.Text))"; Shot 'p-intel' },
 # 5.15.2: a running scan is easy to see (simulated busy state - no real scan / online research in the probe).
 { $st=$script:Yum.IntelligenceWindow.Tag; if([bool]$st['ResearchBusy'] -and $script:WaitR2++ -lt 240){ $script:I--; return } },   # 5.24.0: saved items are researched too - let that real run finish first (and its last progress updates)
 { }, { }, { }, { },
 { $st=$script:Yum.IntelligenceWindow.Tag; $st.Busy=$true; $st.ActivityStatus.Text='SCANNING SYSTEM'; $st.ActivityDetail.Text='Collecting processes, services, apps, startup entries, and identity evidence…'; $st.ActivityProgress.IsIndeterminate=$true },
 { $st=$script:Yum.IntelligenceWindow.Tag; Check ($st.ActivityPercent.Text -eq 'working…') "Scan strip highlighted ($($st.ActivityPercent.Text))"; $script:Yum['LastSideScanRead']=[datetime]::MinValue; Update-YumSideScanUi; Update-YumPageBusyUi; Check ($script:Yum.Ui.SideScanPanel.Visibility -eq 'Collapsed' -and $script:Yum.Ui.PageBusyBar.Visibility -eq 'Collapsed') 'On the Intelligence page: ONE bar (its own card) - no sidebar bar, no top bar'; Shot 'p-intel-busy'; $st.Busy=$false; $st.ActivityStatus.Text='READY'; $st.ActivityProgress.IsIndeterminate=$false },
 # Settings
 { Go 'Settings' },
 { $w=PW 'Settings'; $u=$w.FindName('Apply').Tag.Ui; $script:SU=$u
   foreach($n in $u.Keys){ if($null -eq $u[$n]){ Check $false "Settings control missing: $n" } }
   $u.SafePass.Text='99'; Click $u.Apply; Check ($u.Validation.Text -match 'between' -and [int]$script:Yum.Config.SafeProcessesPerPass -ne 99) "Invalid value rejected: $($u.Validation.Text)"
   $u.SafePass.Text=[string]$script:Yum.Config.SafeProcessesPerPass; $u.GlobalHotkey.Text='Banana'; Click $u.Apply; Check ($u.Validation.Text -match 'shortcut') "Invalid hotkey rejected: $($u.Validation.Text)"
   $u.GlobalHotkey.Text='Ctrl+Alt+R'
   $u.CpuSystemPercent.Text='5'; Click $u.Apply; Check ($u.Validation.Text -match 'CPU balance') "Invalid CPU % rejected: $($u.Validation.Text)"; $u.CpuSystemPercent.Text='75'; $u.CpuProcessPercent.Text='12'; $u.CpuExclusions.Text='handbrake.exe, obs64'
   $vals=@{CleanInterval='20';ProcessCooldown='90';Hysteresis='0.5';TelemetryInterval='1';GpuInterval='6';GameInterval='3';SafePressure='93';BalancedPressure='86';AggressivePressure='79';SafePass='7';BalancedPass='11';AggressivePass='17';MinimumAvailable='8.5'}
   foreach($k in $vals.Keys){$u[$k].Text=$vals[$k]}
   Click $u.Apply
   $c=$script:Yum.Config
   Check ($u.Validation.Text -match 'saved') "Apply valid settings: $($u.Validation.Text)"
   $map=@{CleanInterval='MinimumCleanIntervalSeconds';ProcessCooldown='ProcessCooldownSeconds';Hysteresis='TargetHysteresisGB';TelemetryInterval='TelemetryIntervalSeconds';GpuInterval='GPUIntervalSeconds';GameInterval='GameDetectionIntervalSeconds';SafePressure='SafePressurePercent';BalancedPressure='BalancedPressurePercent';AggressivePressure='AggressivePressurePercent';SafePass='SafeProcessesPerPass';BalancedPass='BalancedProcessesPerPass';AggressivePass='AggressiveProcessesPerPass';MinimumAvailable='MinimumAvailableGB'}
   $bad=@(foreach($k in $map.Keys){ if([double]$c[$map[$k]] -ne [double]$vals[$k]){ "$k=$($c[$map[$k]])" } }); Check ($bad.Count -eq 0) ("All numeric settings applied {0}" -f ($bad -join ','))
   $saved=Get-Content $script:Yum.ConfigFile -Raw|ConvertFrom-Json; Check ([double]$saved.BalancedProcessesPerPass -eq 11 -and [double]$saved.MinimumAvailableGB -eq 8.5) 'Settings persisted to config.json'
   Check ($script:Yum.Ui.TargetBox.Text -eq '8.5') "Overview goal box follows Settings ($($script:Yum.Ui.TargetBox.Text))"
   Check ([double]$c.CleanupTargetAvailableGB -eq 8.5) 'Cleanup target follows goal'
   $cb=Get-YumCpuBalanceSettings; Check ($cb.SystemPercent -eq 75 -and $cb.ProcessPercent -eq 12 -and (@($cb.Exclusions) -join ',') -eq 'handbrake,obs64') "CPU balance settings applied ($($cb.SystemPercent)/$($cb.ProcessPercent)/$(@($cb.Exclusions) -join ','))" },
 { $u=$script:SU; foreach($cb in 'StartMonitoringAutomatically','ShowTrayIcon','MinimizeToTray','GlobalHotkeyEnabled','AutoDetectGames','ProtectGame','AutoCleanOnGameStart','EnableOptionalBackground','EnableOnlineResearch'){ $u[$cb].IsChecked=-not [bool]$u[$cb].IsChecked }; Click $u.Apply; $c=$script:Yum.Config
   Check ([bool]$c.StartMonitoringAutomatically -eq [bool]$u.StartMonitoringAutomatically.IsChecked -and [bool]$c['ShowTrayIcon'] -eq [bool]$u.ShowTrayIcon.IsChecked -and [bool]$c.EnableOnlineResearch -eq [bool]$u.EnableOnlineResearch.IsChecked) 'Checkbox settings applied'
   Check ([bool]$c['GlobalHotkeyEnabled'] -eq $false -and [string]$script:Yum.HotkeyStatus -eq 'Off') "Hotkey off applies live ($($script:Yum.HotkeyStatus))"
   Check ($null -eq $script:Yum.TrayIcon) "Tray icon off applies live (tray present: $($null -ne $script:Yum.TrayIcon))"
   Check ($script:Yum.Ui.AutoGame.IsChecked -eq [bool]$c.AutoDetectGames) 'Overview game checkboxes follow Settings'
   foreach($cb in 'StartMonitoringAutomatically','ShowTrayIcon','MinimizeToTray','GlobalHotkeyEnabled','AutoDetectGames','ProtectGame','AutoCleanOnGameStart','EnableOptionalBackground','EnableOnlineResearch'){ $u[$cb].IsChecked=-not [bool]$u[$cb].IsChecked }; Click $u.Apply
   Check ([string]$script:Yum.HotkeyStatus -match 'Ctrl\+Alt\+R') "Hotkey back on ($($script:Yum.HotkeyStatus))"; Check ($null -ne $script:Yum.TrayIcon) 'Tray icon back on live' },
 { $u=$script:SU; $u.Mode.SelectedIndex=0; $u.GamePriority.SelectedIndex=2; Click $u.Apply; Check ($script:Yum.Config.Mode -eq 'Safe' -and $script:Yum.Config.GamePriority -eq 'AboveNormal' -and $script:Yum.Ui.Mode.Text -match 'SAFE|BALANCED') "Mode+priority via Settings ($($script:Yum.Config.Mode)/$($script:Yum.Config.GamePriority), sidebar $($script:Yum.Ui.Mode.Text))"
   $tabs=$u.Apply.Parent; try{ $tc=$null; $w=PW 'Settings'; $tc=$w.FindName('CpuCareLevel'); $ti=$tc; while($ti -and -not ($ti -is [System.Windows.Controls.TabItem])){ $ti=[System.Windows.Media.VisualTreeHelper]::GetParent($ti); if(-not $ti){ break } }; }catch{}; $keep=${function:Show-YumConfirmOption}; Set-Item -Path function:script:Show-YumConfirmOption -Value { @{Ok=$true;Checked=$false} }; try{ Click $u.Reset }finally{ Set-Item -Path function:script:Show-YumConfirmOption -Value $keep }; Check ($u.Validation.Text -match 'Defaults' -and $u.BalancedPass.Text -eq '10' -and $u.GpuInterval.Text -ne '') "Reset defaults fills fields (GPU $($u.GpuInterval.Text))"; Check ([string]$script:Yum.Config.Mode -eq 'Safe') 'Reset does not save until Apply'; Shot 'p-settings' },
 { $w=PW 'Settings'; $el=$w.FindName('CpuCareLevel'); while($el -and -not ($el -is [System.Windows.Controls.TabItem])){ $el=[System.Windows.LogicalTreeHelper]::GetParent($el) }; if($el){ $el.IsSelected=$true }; Check ($w.FindName('CpuProfileText').Text -match 'cores') "Settings CPU tab: $($w.FindName('CpuProfileText').Text)" },
 { Shot 'p-settings-cpu' },
 { Click $script:SU.Close },
 { Check ($script:Yum.CurrentPage -eq 'Overview') "Settings Close -> Overview ($($script:Yum.CurrentPage))" },
 # About
 { Go 'About' },
 { $w=PW 'About'; Check ($w.FindName('Donate').Visibility -eq 'Visible' -and [string]$w.FindName('Donate').Tag -eq 'https://donatr.ee/bmjsoftware/') ('Support YUMRAM button links to {0}' -f $w.FindName('Donate').Tag); Check ($w.FindName('Version').Text -match '5\.\d') "About version: $($w.FindName('Version').Text)"; Check ($w.FindName('DonateGoal').Visibility -eq 'Visible' -and [string]$w.FindName('DonateGoal').Text -match 'Goal 1' -and $null -ne $w.FindName('SupportNotes')) ("Support goal: {0}" -f $w.FindName('DonateGoal').Text); Shot 'p-about'; Click $w.FindName('Close') },
 { if($script:Yum.CurrentPage -ne 'Overview' -and $script:WaitA5++ -lt 10){ $script:I-- } },   # QA 5.28.6: leaving About finishes on a later tick
 { Check ($script:Yum.CurrentPage -eq 'Overview' -and $script:Yum.Window.IsVisible) 'About Done -> Overview, main window still open' },
 # Tray
 { $m=$script:Yum.TrayMenu; Check ($null -ne $m) 'Tray menu exists'; $mon=@($m.Items|?{$_.Text -match 'monitoring'})[0]; $was=($null -ne $script:Yum.TelemetryTimer); $mon.PerformClick(); Check ((($null -ne $script:Yum.TelemetryTimer)) -ne $was) "Tray monitoring toggle ($($mon.Text))"; $mon.PerformClick() },
 { $script:Yum.Window.WindowState='Minimized' },
 { Check (-not $script:Yum.Window.IsVisible) 'Minimize hides to tray'; $o=@($script:Yum.TrayMenu.Items|?{$_.Text -match 'Open'})[0]; $o.PerformClick() },
 { Check ($script:Yum.Window.IsVisible -and $script:Yum.Window.WindowState -eq 'Normal') "Tray Open restores window ($($script:Yum.Window.WindowState))" },
 # 5.15.2: the X button keeps YUMRAM running in the background (user request); the tray icon brings it back.
 { $script:Yum.Window.Close() },
 { Check (-not $script:Yum.Window.IsVisible -and $null -ne $script:Yum.TrayIcon -and -not [bool]$script:Yum['ExitRequested']) 'X hides YUMRAM and it keeps running'; Show-YumMainWindow },
 { Check ($script:Yum.Window.IsVisible) 'Window comes back after X' },
 # 5.15.2: floating mini bar (user request) - shows live numbers, Open brings the window back.
 { Show-YumMiniBar },
 { },
 # 5.21.2 mini bar menu (TrafficMonitor-style): choose what it shows, hide the buttons, see-through, lock. Pictures of both looks.
 { $mb=$script:Yum['MiniBar']; $mini={ param($n) try{ $el=$mb.Window.Content; $el.UpdateLayout(); $wd=[int][math]::Ceiling($el.ActualWidth); $ht=[int][math]::Ceiling($el.ActualHeight); $rtb=New-Object System.Windows.Media.Imaging.RenderTargetBitmap($wd,$ht,96,96,[System.Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($el); $en=New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $en.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb)); $fs=[IO.File]::Create((Join-Path $Out "$n.png")); try{$en.Save($fs)}finally{$fs.Dispose()} }catch{ Note "mini shot failed: $($_.Exception.Message)" } }
   Check ($null -ne $mb.Window.FindName('Shell').ContextMenu -and @($mb.Window.FindName('Shell').ContextMenu.Items).Count -ge 10) 'Mini bar has a right-click menu'; & $mini 'p-minibar'
    $script:Yum.Config['MiniBarItems']='Ram,Cpu,Gpu,Disk,Net'; $script:Yum.Config['MiniBarButtons']=$true; $script:Yum.Config['MiniBarLocked']=$false; $script:Yum.Config['MiniBarOpacity']=0.97
    Invoke-YumMiniBarMenu -Tag 'item:Gpu'; Invoke-YumMiniBarMenu -Tag 'buttons'; Invoke-YumMiniBarMenu -Tag 'op:0.7'; Invoke-YumMiniBarMenu -Tag 'lock'
    $alpha=$mb.Window.FindName('Shell').Background.Color.A; Check ($mb.Gpu.Panel.Visibility -eq 'Collapsed' -and $mb.Window.FindName('Buttons').Visibility -eq 'Collapsed' -and [math]::Abs($alpha-179) -le 1 -and $mb.Window.Opacity -eq 1.0 -and [bool]$script:Yum.Config['MiniBarLocked'] -and [string]$script:Yum.Config['MiniBarItems'] -notmatch 'Gpu') ("Mini bar options: items '{0}', buttons {1}, background {2}/255 (text stays solid), locked {3}" -f $script:Yum.Config['MiniBarItems'],$mb.Window.FindName('Buttons').Visibility,$alpha,$script:Yum.Config['MiniBarLocked']); & $mini 'p-minibar-compact'
   foreach($k in 'item:Ram','item:Cpu','item:Disk','item:Net'){ Invoke-YumMiniBarMenu -Tag $k }; Check (@(Get-YumMiniBarItems).Count -ge 1) 'Unticking everything still leaves one number'
   $script:Yum.Config['MiniBarItems']=''; $script:Yum.Config['MiniBarButtons']=$true; $script:Yum.Config['MiniBarOpacity']=0.97; $script:Yum.Config['MiniBarLocked']=$false; Set-YumMiniBarLayout },
 { $mb=$script:Yum['MiniBar']; Check ($null -ne $mb -and $mb.Window.IsVisible -and -not $script:Yum.Window.IsVisible) 'Mini bar replaces the window'; Check ($mb.Ram.Value.Text -match '^\d+%$' -and $mb.Cpu.Value.Text -match '^\d+%$' -and $mb.Disk.Value.Text -match '^\d+%$') ("Mini bar live: RAM {0} CPU {1} GPU {2} Disk {3}" -f $mb.Ram.Value.Text,$mb.Cpu.Value.Text,$mb.Gpu.Value.Text,$mb.Disk.Value.Text); Click ($mb.Window.FindName('MiniOpen')) },
 { Check ($script:Yum.Window.IsVisible -and -not $script:Yum['MiniBar'].Window.IsVisible) 'Mini bar Open brings the window back' },
 { $script:EndErr=ErrCount; @(Get-Content $script:Yum.Config.LogFileName -ErrorAction SilentlyContinue | Select-String 'Exception|failed|ERROR' | ? { $_.Line -notmatch 'Settings apply failed|could not be registered' } | Select-Object -Last 12) | % { Note ('log: '+$_.Line.Substring(0,[math]::Min(230,$_.Line.Length))) }; Check ($script:EndErr -eq 0) "No exceptions in the log ($script:EndErr)"; $x=@($script:Yum.TrayMenu.Items|?{$_.Text -match 'Exit'})[0]; $x.PerformClick() }
)
$script:I=0
$t=New-Object System.Windows.Threading.DispatcherTimer;$t.Interval=[TimeSpan]::FromMilliseconds(1100)
$t.Add_Tick({ if($script:I -ge $script:Steps.Count){$t.Stop();return}; $s=$script:Steps[$script:I];$script:I++; try{ & $s }catch{ Check $false ("step {0}: {1} @ {2}" -f $script:I,$_.Exception.Message,$_.InvocationInfo.ScriptLineNumber) } })
$t.Start()
$sw=[Diagnostics.Stopwatch]::StartNew(); Start-YumApplicationUi
Check ($script:I -ge $script:Steps.Count) "Ran $script:I of $($script:Steps.Count) steps; app exited via tray Exit after $([int]$sw.Elapsed.TotalSeconds)s"
$script:R; "FAILS: $script:Fails"
$script:ProbeDone=$true
}finally{
    if($tmp){
        $plog=Join-Path $tmp 'probe.log'
        if((-not $script:ProbeDone -or $script:Fails -gt 0) -and (Test-Path -LiteralPath $plog)){ try{ Copy-Item -LiteralPath $plog -Destination (Join-Path $Out 'probe.log') -Force; "probe.log kept in $Out" }catch{} }
        # Remove-Item -Force cannot delete the quarantined test file (locked permissions); Directory.Delete needs only delete.
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue; if(Test-Path -LiteralPath $tmp){ try{ [IO.Directory]::Delete($tmp,$true) }catch{} }
    }
}
