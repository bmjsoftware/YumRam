#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15.2: Disk cleanup page (Core\DiskCleanup.ps1 does the work). Measuring, cleaning and folder analysis run in a
# background runspace; the UI thread only polls and renders, like the Windows bloat page.

function Start-YumDiskWork {
    param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done,[string]$Busy='Working…',[scriptblock]$Tick)
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($Shared,[string]$Root,$Arg,[string]$WorkText) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Native.ps1','Core\DiskCleanup.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Shared
        & ([scriptblock]::Create($WorkText)) $Arg
    }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root).AddArgument($Argument).AddArgument($Work.ToString())
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Done=$Done;Tick=$Tick}
    $t=New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval=[TimeSpan]::FromMilliseconds(250)
    $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag
        if(-not $j.Handle.IsCompleted){ if($null -ne $j.Tick){ try{ & $j.Tick $j.State }catch{} }; return }
        $s.Stop()
        $res=$null
        try{ $res=$j.Ps.EndInvoke($j.Handle) }catch{ try{Write-YumLogException -Context 'Disk cleanup background work failed' -Exception $_.Exception}catch{} }
        try{$j.Ps.Dispose()}catch{}
        try{ & $j.Done $j.State $res }catch{ try{Write-YumLogException -Context 'Disk cleanup page update failed' -Exception $_.Exception}catch{} }
    })
    if($null -ne $State){ $State.Busy=$true; $State.Ui.Details.Text=$Busy; Update-YumDiskButtons -State $State }
    $t.Start()
}

function Set-YumCleanProgress {
    # 5.17.1 (user: "loading bar indicating when clean is finished, then update automatically"): a progress strip above
    # the list - which category is being cleaned, how many are done, time so far; then "finished", the list re-measures
    # by itself and the strip says when it is up to date.
    param([hashtable]$State)
    $p=$State['Progress']; $ui=$State.Ui
    $m=$State['Measure']
    if($null -eq $p -and $null -ne $m){
        # Measuring (opening the page, "Check again"): which category, how many of how many, found so far.
        $ui.CleanProgress.Visibility='Visible'
        $ui.CleanProgress.ToolTip='Measuring every category - nothing is removed. The list fills in when it is done.'
        $mt=[math]::Max(1,[int]$m.Total); $md=[math]::Min($mt,[int]$m.Done); $ms=[int]([DateTime]::Now-[datetime]$m.Started).TotalSeconds
        $ui.CleanProgressBar.IsIndeterminate=$false
        $ui.CleanProgressBar.Foreground=Get-YumBrush '#A855F7'
        $ui.CleanProgressBar.Value=$(if([int]$m.Total -gt 0){[math]::Min(99,100*($md+0.3)/$mt)}else{2})
        $ui.CleanProgressText.Text=('Measuring: {0}…' -f $(if([string]$m.Current){[string]$m.Current}else{'getting ready'}))
        $ui.CleanProgressCount.Text=$(if([int]$m.Total -gt 0){'{0} of {1}  •  {2} found  •  {3} s' -f $md,$mt,(Format-YumBytes ([double]$m.Found)),$ms}else{'{0} s' -f $ms})
        return
    }
    if($null -eq $p){ $ui.CleanProgress.Visibility='Collapsed'; return }
    $ui.CleanProgress.Visibility='Visible'
    $ui.CleanProgress.ToolTip=if([bool]$p.Finished){'Every ticked category is done; the list above was measured again. Details are under LAST CLEAN.'}else{'Cleaning one category at a time. A big one (like a previous Windows installation) can take a few minutes.'}
    $total=[math]::Max(1,[int]$p.Total); $done=[math]::Min($total,[int]$p.Done)
    $secs=[int]([DateTime]::Now-[datetime]$p.Started).TotalSeconds
    $time=if($secs -ge 60){'{0}:{1:00}' -f [int][math]::Floor($secs/60),($secs%60)}else{'{0} s' -f $secs}
    if(-not [bool]$p.Finished){
        $ui.CleanProgressBar.Foreground=Get-YumBrush '#A855F7'
        # Part of a step while a category runs, so the bar moves from the start.
        $ui.CleanProgressBar.Value=[math]::Min(99,100*($done+0.15)/$total)
        $now=if([string]$p.Current){[string]$p.Current}else{'Starting'}
        $ui.CleanProgressText.Text=('Cleaning: {0}{1}' -f $now,$(if([bool]$p.Slow){' (big folder, a few minutes)'}else{'…'}))
        $ui.CleanProgressCount.Text=('{0} of {1}  •  {2}  •  {3}' -f $done,$total,(Format-YumBytes ([double]$p.Freed)),$time)
        return
    }
    $ui.CleanProgressBar.Value=100
    $ui.CleanProgressBar.Foreground=Get-YumBrush '#34D399'
    if([bool]$p['Refreshing']){
        $ui.CleanProgressText.Text=('Finished - freed {0}. Updating the list…' -f (Format-YumBytes ([double]$p.Freed)))
    } else {
        $ui.CleanProgressText.Text=(' Finished - freed {0}. List updated.' -f (Format-YumBytes ([double]$p.Freed)))
    }
    if(-not $p['Took']){ $p.Took=$time }
    $ui.CleanProgressCount.Text=('took {1}' -f $total,$p.Took)
}

function Start-YumDiskClean {
    # Cleans the given categories in the background with the progress strip; then re-measures the list by itself.
    param([hashtable]$State,[string[]]$Keys)
    $st=$State; $rows=@($Keys)
    $prog=[hashtable]::Synchronized(@{Done=0;Total=$rows.Count;Current='';Slow=$false;Freed=0L;Finished=$false;Started=[DateTime]::Now})
    $st.Progress=$prog
    Set-YumCleanProgress -State $st
    Start-YumDiskWork -State $st -Busy ('Cleaning {0} categories…' -f $rows.Count) -Argument @{Keys=[string[]]$rows;Progress=$prog} -Work { param($a) Invoke-YumDiskCleanup -Keys $a.Keys -Progress $a.Progress } -Tick { param($st1) Set-YumCleanProgress -State $st1 } -Done {
        param($st2,$res)
        $st2.Busy=$false
        $x=@($res)[0]
        if($null -ne $st2['Progress']){ $st2.Progress.Finished=$true; $st2.Progress.Done=$st2.Progress.Total; $st2.Progress.Freed=[long]$x.Freed; $st2.Progress.Refreshing=$true; Set-YumCleanProgress -State $st2 }
        $lines=@($x.Rows | ForEach-Object { '{0}: {1}{2}' -f $_.Name,(Format-YumBytes $_.Freed),$(if($_.Skipped -gt 0){(' ({0:N0} in use, skipped)' -f $_.Skipped)}elseif($_.Note){' ('+$_.Note+')'}else{''})+$(if($null -ne $_.PSObject.Properties['Left'] -and $_.Left){' ('+$_.Left+')'}else{''}) })
        $msg=('Freed {0}. Windows drive free: {1} -> {2}.' -f (Format-YumBytes $x.Freed),(Format-YumBytes $x.DriveFreeBefore),(Format-YumBytes $x.DriveFreeAfter))
        # 5.28.8: the Recycle Bins of other drives are emptied too - say what all drives gained together.
        if($x.PSObject.Properties['Drives'] -and [int]$x.Drives -gt 1){ $msg+=(' All {0} drives together gained {1}.' -f [int]$x.Drives,(Format-YumBytes ([math]::Max(0L,[long]$x.AllFreeAfter-[long]$x.AllFreeBefore)))) }
        $st2.Ui.LastResult.Text=($msg+[Environment]::NewLine+($lines -join [Environment]::NewLine))
        try{ Show-YumToast -Text $msg }catch{}
        Start-YumDiskMeasure -State $st2 -After $msg
    }
}

function Update-YumDiskButtons {
    param([hashtable]$State)
    $b=[bool]$State.Busy
    foreach($n in 'Reload','CleanSelected'){ $State.Ui[$n].IsEnabled=-not $b }
}

function Update-YumDiskSummary {
    param([hashtable]$State)
    $ui=$State.Ui
    $sel=@($State.Rows | Where-Object { -not $_.Locked })
    $ui.SumJunk.Text=Format-YumBytes (Get-YumSum $sel 'Bytes')
    try{ $d=New-Object IO.DriveInfo ($env:SystemDrive); $usedPct=100*(1-$d.AvailableFreeSpace/[double]$d.TotalSize); $ui.SumDrive.Text=('{0} of {1}' -f (Format-YumBytes $d.AvailableFreeSpace),(Format-YumBytes $d.TotalSize)); $ui.SumDriveBar.Value=$usedPct
         # 5.28.8 (QA): the same rule as Health and the Overview card - under 10% free red, under 15% amber.
         $sfu=Get-YumDiskFullness -Free $d.AvailableFreeSpace -Total $d.TotalSize
         $ui.SumDriveBar.Foreground=Get-YumBrush $(if($sfu.State -eq 'Bad'){'#F87171'}elseif($sfu.State -eq 'Warning'){'#FBBF24'}else{'#7DD3FC'}) }catch{}
    # 5.27.3 (user: "disk cleanup for more than one drive"): the other drives' free space under the Windows drive.
    try{
        $sys=([string]$env:SystemDrive).TrimEnd('\').ToUpperInvariant()
        $others=@([IO.DriveInfo]::GetDrives() | Where-Object { try{ $_.DriveType -in 'Fixed','Removable' -and $_.IsReady -and $_.TotalSize -gt 0 -and $_.Name.TrimEnd('\').ToUpperInvariant() -ne $sys }catch{$false} })
        if($others.Count){
            $ui.SumDrivesMore.Text=(($others | ForEach-Object { '{0} {1} free' -f $_.Name.TrimEnd('\'),(Format-YumBytes $_.AvailableFreeSpace) }) -join '  •  ')
            $ui.SumDrivesMore.ToolTip=(($others | ForEach-Object { $pct=[math]::Round(100*(1-$_.AvailableFreeSpace/[double]$_.TotalSize)); '{0} {1}: {2} free of {3} ({4}% full)' -f $_.Name.TrimEnd('\'),$(if($_.VolumeLabel){$_.VolumeLabel}else{'Local disk'}),(Format-YumBytes $_.AvailableFreeSpace),(Format-YumBytes $_.TotalSize),$pct }) -join "`n")
            $ui.SumDrivesMore.Visibility='Visible'
        } else { $ui.SumDrivesMore.Visibility='Collapsed' }
    }catch{}
    $ui.SumFreed.Text=Format-YumBytes ([double]$script:Yum.Config['DiskCleanupFreedTotal'])
    $ui.AutoClean.IsChecked=[bool]$script:Yum.Config['DiskAutoClean']
    $last=[string]$script:Yum.Config['DiskCleanupLast']
    $ui.AutoLast.Text=if($last){'last clean '+([datetime]$last).ToString('d MMM HH:mm')}else{'never cleaned yet'}
}

function Get-YumDiskPickable {
    # Rows a tick can apply to: every category that is not locked (locked = needs administrator).
    # 5.16.3 (user: "Select all doesn't tick everything"): empty categories are ticked too - cleaning them does nothing.
    param([hashtable]$State)
    # 5.29.3: nor one where everything is left alone (a folder in an unusual place).
    return @(@($State.Rows) | Where-Object { -not [bool]$_.Locked -and -not ($null -ne $_.PSObject.Properties['AllLeftAlone'] -and [bool]$_.AllLeftAlone) })
}
function Set-YumDiskPickAll {
    param([hashtable]$State,[bool]$On)
    foreach($r in Get-YumDiskPickable -State $State){ $r.Selected=$On; if($On){ $State.Picked[[string]$r.Key]=$true }else{ [void]$State.Picked.Remove([string]$r.Key) } }
    # Rebuild the list so every tick box shows its row again (a plain refresh did not always redraw them).
    try{ $sel=$State.Ui.Junk.SelectedIndex; $State.Ui.Junk.ItemsSource=$null; $State.Ui.Junk.ItemsSource=$State.Rows; $State.Ui.Junk.SelectedIndex=$sel }catch{}
    Update-YumDiskPickAll -State $State
}
function Update-YumDiskPickAll {
    param([hashtable]$State)
    try{ $p=@(Get-YumDiskPickable -State $State); $State.Ui.PickAll.IsChecked=($p.Count -gt 0 -and @($p | Where-Object { -not [bool]$_.Selected }).Count -eq 0) }catch{}
}

function Set-YumDiskRows {
    param([hashtable]$State,$Rows)
    $State.Rows=@($Rows | Where-Object { $null -ne $_ })
    $State.Picked=@{}; foreach($r in $State.Rows){ if([bool]$r.Selected){ $State.Picked[$r.Key]=$true } }
    $State.Ui.Junk.ItemsSource=$null
    $State.Ui.Junk.ItemsSource=$State.Rows
    Update-YumDiskPickAll -State $State
    Update-YumDiskSummary -State $State
}

function Start-YumDiskMeasure {
    param([hashtable]$State,[string]$After='')
    $State.After=$After
    # 5.27.3 (user: "loading bar on disk cleanup page"): measuring shows the same strip as cleaning, category by category.
    $State.Measure=[hashtable]::Synchronized(@{Total=0;Done=0;Current='';Found=0.0;Started=[DateTime]::Now})
    Set-YumCleanProgress -State $State
    Start-YumDiskWork -State $State -Busy 'Measuring caches and leftovers…' -Work { param($a) Measure-YumDiskJunk -Progress $a.Progress } -Argument @{Progress=$State.Measure} -Tick { param($st1) Set-YumCleanProgress -State $st1 } -Done {
        param($st,$res)
        $st.Busy=$false
        $st.Measure=$null; Set-YumCleanProgress -State $st
        Set-YumDiskRows -State $st -Rows @($res)
        # 5.17.1: the list is up to date again after a clean - say so on the progress strip.
        if($null -ne $st['Progress'] -and [bool]$st.Progress['Refreshing']){ $st.Progress.Refreshing=$false; Set-YumCleanProgress -State $st }
        $st.Ui.Details.Text=if($st.After){[string]$st.After}else{('Measured {0:T}. Tick what to clean, or click a line to read what it is.' -f (Get-Date))}
        Update-YumDiskButtons -State $st
    }
}

function Update-YumDiskExplanation {
    param([hashtable]$State)
    $ui=$State.Ui;$it=$ui.Junk.SelectedItem
    if($null -eq $it){ $ui.ExplainBody.Visibility='Collapsed'; return }
    $ui.ExplainBody.Visibility='Visible'
    $ui.ExplainTitle.Text=[string]$it.Name
    $ui.ExplainSub.Text=('{0}  •  {1}  •  advice: {2}' -f $it.SizeText,$it.SubTitle,$(if($it.Advice -eq 'Clean'){'Clean (recommended)'}else{'Your call'}))
    $left=$(if($null -ne $it.PSObject.Properties['LeftAlone']){ Get-YumLeftAloneText -Items $it.LeftAlone }else{ '' })
    $ui.ExplainWhy.Text=[string]$it.Why+$(if($left){ "`n`n"+$left }else{ '' })
    $ui.ExplainEffect.Text=[string]$it.Effect
    $ui.ExplainUndo.Text=Get-YumCleanupUndoText -Key ([string]$it.Key)
}

function Set-YumHeaderReflow {
    # 5.28.7 (GitHub #49): a page header with the title on the left and a row of buttons on the right. When the
    # buttons would leave the title less than -MinText px, they move to their own row under the title (left-aligned,
    # wrapping when even that is too narrow) and come back when the window is wider again.
    param($Grid,$Buttons,[double]$MinText=380)
    if($null -eq $Grid -or $null -eq $Buttons){ return }
    $Grid.Tag=@{Buttons=$Buttons;MinText=$MinText;Below=$null}
    $apply={ param($g)
        $c=$g.Tag; $b=$c.Buttons; $w=[double]$g.ActualWidth; if($w -le 0){ return }
        $b.Measure((New-Object Windows.Size ([double]::PositiveInfinity),([double]::PositiveInfinity)))
        $below=(($w-$b.DesiredSize.Width-16) -lt $c.MinText)
        if($below -eq $c.Below){ return }
        $c.Below=$below
        if($below){ [Windows.Controls.Grid]::SetRow($b,1); [Windows.Controls.Grid]::SetColumn($b,0); [Windows.Controls.Grid]::SetColumnSpan($b,2); $b.Margin=(New-Object Windows.Thickness 0,12,0,0); $b.HorizontalAlignment='Left' }
        else{ [Windows.Controls.Grid]::SetRow($b,0); [Windows.Controls.Grid]::SetColumn($b,1); [Windows.Controls.Grid]::SetColumnSpan($b,1); $b.Margin=(New-Object Windows.Thickness 16,0,0,0); $b.HorizontalAlignment='Stretch' }
    }
    $Grid.Resources['YumReflow']=$apply
    $Grid.Add_SizeChanged({ param($s,$e) try{ & $s.Resources['YumReflow'] $s }catch{} })
    $Grid.Add_Loaded({ param($s,$e) try{ & $s.Resources['YumReflow'] $s }catch{} })
}

function Show-YumDiskCleanup {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\DiskCleanup.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'CleanProgress','CleanProgressText','CleanProgressCount','CleanProgressBar','PickAll','Junk','Reload','AdminPill','AdminText','RestartAdmin','SumJunk','SumDrive','SumDriveBar','SumDrivesMore','UsageView','UsageExplorer','Orphans','Duplicates','Shred','Wipe','ShredMenu','SumFreed','AutoClean','AutoLast','CleanSelected','ExplainTitle','ExplainSub','ExplainWhy','ExplainBody','ExplainEffect','ExplainUndo','LastResult','OpenFolder','SeeDeleted','Close','Details'){$ui[$n]=$window.FindName($n);if($null -eq $ui[$n]){throw "Disk cleanup page control missing: $n"}}
        $state=@{Window=$window;Ui=$ui;Rows=@();Picked=@{};Busy=$false;Progress=$null}
        $window.Tag=$state
        try{ Set-YumHeaderReflow -Grid $window.FindName('HeaderGrid') -Buttons $window.FindName('HeaderButtons') }catch{}
        foreach($c in 'Junk','Reload','AutoClean','CleanSelected','Close'){$ui[$c].Tag=$state}
        if(Test-YumIsElevated){$ui.AdminPill.Visibility='Collapsed';$ui.RestartAdmin.Visibility='Collapsed'}else{$ui.AdminText.Text='YUMRAM is not running as administrator, so Windows'' own leftovers (old updates, logs, Windows.old) are locked.'}
        $ui.RestartAdmin.Add_Click({ try{ [void](Restart-YumAsAdministrator) }catch{} })
        # Tick boxes live in the list rows; one handler for all of them.
        $ui.Junk.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $cb=$e.OriginalSource; if($cb -is [System.Windows.Controls.CheckBox]){ $st=$s.Tag; $k=[string]$cb.Tag; if([bool]$cb.IsChecked){$st.Picked[$k]=$true}else{[void]$st.Picked.Remove($k)}
                # 5.16.2 (user: "when I tick one and scroll, it unticks"): the list reuses row visuals while scrolling and
                # re-reads Selected from the row, so the row itself must remember the tick.
                foreach($r in @($st.Rows)){ if([string]$r.Key -eq $k){ $r.Selected=[bool]$cb.IsChecked } }
                Update-YumDiskPickAll -State $st } }catch{} })
        # 5.16.2 (user request): Select all / none.
        $ui.PickAll.Tag=$state
        $ui.PickAll.Add_Click({param($s,$e) try{ Set-YumDiskPickAll -State $s.Tag -On ([bool]$s.IsChecked) }catch{} })
        $ui.Junk.Add_SelectionChanged({param($s,$e)try{ Update-YumDiskExplanation -State $s.Tag }catch{}})
        $ui.Reload.Add_Click({param($s,$e) $s.Tag.Progress=$null; Set-YumCleanProgress -State $s.Tag; Start-YumDiskMeasure -State $s.Tag })
        $ui.AutoClean.Add_Click({param($s,$e) try{ Update-YumConfigValue -Name DiskAutoClean -Value ([bool]$s.IsChecked); Show-YumToast -Text $(if([bool]$s.IsChecked){'Automatic weekly clean on: temporary files, crash reports, old logs and old update downloads.'}else{'Automatic weekly clean off.'}) }catch{} })
        $ui.CleanSelected.Add_Click({param($s,$e)
            $st=$s.Tag; if($st.Busy){return}
            $keys=@($st.Picked.Keys); $rows=@($st.Rows | Where-Object { $keys -contains $_.Key -and -not $_.Locked -and ($_.Bytes -gt 0 -or [string]$_.Special) })
            if($rows.Count -eq 0){ $st.Ui.Details.Text='Tick at least one category that has something to clean.'; return }
            $total=Format-YumBytes (Get-YumSum $rows 'Bytes')
            $names=($rows | ForEach-Object { '  •  {0}  ({1})' -f $_.Name,$_.SizeText }) -join [Environment]::NewLine
            foreach($x in $rows){ foreach($f in @($x.LeftAlone | Where-Object { $null -ne $_ })){ $names+="`nPart of `"{0}`" is left alone: {1}" -f $x.Name,$f.Folder } }   # 5.29.3
            $note=Get-YumCleanupQuestionNote -Keys ([string[]]@($rows | ForEach-Object { [string]$_.Key })); $warn=''
            # 5.15.3: say which open programs hold caches - their files in use are skipped, so close them for the full result.
            try{ $open=@(Get-YumOpenCacheApps -Keys @($rows | ForEach-Object { $_.Key })); if($open.Count){ $warn+=("`n`nOpen now: {0}. Their files in use are skipped - close them first for the biggest result, or clean anyway." -f ($open -join ', ')) } }catch{}
            $r=[System.Windows.MessageBox]::Show($script:Yum.Window,("Clean about {0}?`n`n{1}{2}`n`n{3}" -f $total,$names,$warn,[string]$note.Text),'YUMRAM - Disk cleanup',[System.Windows.MessageBoxButton]::YesNo,$(if($note.Own){[System.Windows.MessageBoxImage]::Warning}else{[System.Windows.MessageBoxImage]::Question}),$(if($note.Own){[System.Windows.MessageBoxResult]::No}else{[System.Windows.MessageBoxResult]::Yes}))
            if($r -ne [System.Windows.MessageBoxResult]::Yes){return}
            Start-YumDiskClean -State $st -Keys ([string[]]@($rows | ForEach-Object { $_.Key }))
        })
        # 5.28.8 (CEO group 6): YUMRAM's own view of what uses each drive (UI\DiskUsageDialog.ps1).
        $ui.UsageView.Add_Click({param($s,$e) try{ Show-YumDiskUsage }catch{ try{ Write-YumLogException -Context 'What''s using this drive window failed' -Exception $_.Exception }catch{} } })
        $ui.UsageExplorer.Add_Click({param($s,$e) try{ Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList 'shell:MyComputerFolder' }catch{} })
        $ui.Duplicates.Add_Click({param($s,$e) try{ Show-YumDuplicateFinder }catch{ try{ Write-YumLogException -Context 'Find duplicates window failed' -Exception $_.Exception }catch{} } })
        $ui.Orphans.Add_Click({param($s,$e) try{ Show-YumOrphanLeftovers }catch{ try{ Write-YumLogException -Context 'Leftovers window failed' -Exception $_.Exception }catch{} } })
        # 5.27.8: file shredder - pick files, YUMRAM asks, then shreds them in the background.
        $ui.Shred.Add_Click({param($s,$e)
            try{
                $dlg=New-Object Microsoft.Win32.OpenFileDialog; $dlg.Title='Choose files to shred (there is no way back)'; $dlg.Multiselect=$true; $dlg.CheckFileExists=$true
                if(-not $dlg.ShowDialog($script:Yum.Window)){ return }
                Start-YumShredRun -Paths ([string[]]@($dlg.FileNames))
            }catch{ try{ Write-YumLogException -Context 'Shredder failed' -Exception $_.Exception }catch{} }
        })
        # 5.28.4: wipe free space (hard drives). Pressed again while it runs, it offers to stop.
        $ui.Wipe.Add_Click({param($s,$e) try{ Start-YumFreeSpaceWipeRun -Button $s }catch{ try{ Write-YumLogException -Context 'Free-space wipe failed' -Exception $_.Exception }catch{} } })
        if($script:Yum['WipeJob']){ $ui.Wipe.Content=('Stop wiping {0}:' -f $script:Yum['WipeJob'].Letter) }        $ui.ShredMenu.IsChecked=(Test-YumShredMenu)
        $ui.ShredMenu.Add_Click({param($s,$e) try{ Set-YumShredMenu -On ([bool]$s.IsChecked); Show-YumToast -Text $(if($s.IsChecked){'Right-click a file or folder > Show more options > Shred with YUMRAM.'}else{'Shred with YUMRAM removed from the right-click menu.'}) }catch{ $s.IsChecked=(Test-YumShredMenu); [void](Show-YumProblem -Heading 'Shred with YUMRAM couldn''t be changed in the right-click menu.' -Message 'Nothing was changed.' -ErrorInfo $_ -Context 'Shredder: right-click menu') } })   # 5.28.9 (TODO 174): plain words, the error goes to the log
        $ui.OpenFolder.Tag=$state; $ui.SeeDeleted.Tag=$state
        $ui.OpenFolder.Add_Click({param($s,$e)
            try{ $it=$s.Tag.Ui.Junk.SelectedItem; if($null -eq $it){return}
                 if($it.Key -eq 'Recycle'){ Start-Process explorer.exe -ArgumentList 'shell:RecycleBinFolder'; return }
                 $roots=@($it.LeftAlone | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.Folder })+@($it.Roots); if($roots.Count -eq 0){ $s.Tag.Ui.Details.Text='Nothing to show: this category has nothing on this PC right now.'; return }
                 foreach($r in @($roots | Select-Object -First 3)){ Start-Process explorer.exe -ArgumentList ('"{0}"' -f $r) }
                 if($roots.Count -gt 3){ $s.Tag.Ui.Details.Text=('Opened 3 of {0} folders: {1}' -f $roots.Count,($roots -join '; ')) } }catch{} })
        $ui.SeeDeleted.Add_Click({param($s,$e)
            try{ $p=Get-YumDiskCleanupLogPath; if(Test-Path -LiteralPath $p){ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $p) } else { $s.Tag.Ui.Details.Text='Nothing has been cleaned yet.' } }catch{} })
        $ui.Close.Add_Click({param($s,$e)$s.Tag.Window.Close()})
        Update-YumDiskSummary -State $state
        Start-YumDiskMeasure -State $state
        if(-not (Enter-YumPage -Key 'DiskCleanup' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Disk cleanup' -ErrorInfo $_ -Context 'Disk cleanup page failed' -OnRetry { Show-YumDiskCleanup }) }   # 5.28.9 (TODO 174)
}

function Start-YumShredRun {
    # Asks first (always - shredding cannot be undone), then shreds in the background and reports the result.
    param([string[]]$Paths)
    $Paths=@($Paths | Where-Object { $_ } | Select-Object -Unique)
    if(-not $Paths.Count){ return }
    if($script:Yum['ShredBusy']){ Show-YumMessage -Message 'YUMRAM is still shredding the last files - try again in a moment.' -Title 'YUMRAM - Shredder' -Buttons 'OK' -Icon 'Information'; return }
    $refused=@($Paths | ForEach-Object { $w=Get-YumShredRefusal -Path $_; if($w){ '  •  {0} - {1}' -f [IO.Path]::GetFileName($_.TrimEnd('\')),$w } })
    $okPaths=@($Paths | Where-Object { -not (Get-YumShredRefusal -Path $_) })
    if(-not $okPaths.Count){ Show-YumMessage -Message ("YUMRAM will not shred this:`n`n{0}" -f ($refused -join "`n")) -Title 'YUMRAM - Shredder' -Buttons 'OK' -Icon 'Warning'; return }
    # Counted with the shredder's own walk (links are not followed), so the question matches what will happen. 5.29.3: in the
    # background - a folder with tens of thousands of files made the window wait.
    $script:Yum['ShredBusy']=$true
    try{ Set-YumFooter ' Shredder: counting the files you picked...' }catch{}
    Start-YumShredWork -Paths ([string[]]$okPaths) -Command 'Get-YumShredCount' -With @{Paths=[string[]]$okPaths;Refused=[string[]]$refused} -Then {
        param($Found,$With)
        $script:Yum['ShredBusy']=$false
        if($null -eq $Found){ Show-YumMessage -Message 'YUMRAM could not count these files, so nothing was shredded.' -Title 'YUMRAM - Shredder' -Buttons 'OK' -Icon 'Warning'; return }
        Invoke-YumShredAsked -Paths $With.Paths -Found $Found -Refused $With.Refused
    }
}

function Start-YumShredWork {
    # Runs one shredder function in the background and hands its result ($null = it failed) and -With to -Then, in the window.
    param([string[]]$Paths,[string]$Command,[scriptblock]$Then,$With=$null)
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,[string]$C,[string[]]$P) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\Shredder.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; & $C -Paths $P }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Command).AddArgument([string[]]$Paths)
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(200); $t.Tag=@{Ps=$ps;Handle=$ps.BeginInvoke();Then=$Then;With=$With}
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){ return }; $s.Stop()
        $r=$null; try{ $r=@($j.Ps.EndInvoke($j.Handle)) | Select-Object -Last 1 }catch{ try{ Write-YumLogException -Context 'Shredder failed' -Exception $_.Exception }catch{} }
        try{ $j.Ps.Dispose() }catch{}
        try{ & $j.Then $r $j.With }catch{ $script:Yum['ShredBusy']=$false; try{ Write-YumLogException -Context 'Shredder window failed' -Exception $_.Exception }catch{} }
    })
    $t.Start()
}

function Get-YumShredQuestion {
    # The question before shredding, in full: what, how much, and everything that will not be shredded.
    param([string[]]$Paths,$Found,[string[]]$Refused=@())
    $okPaths=@($Paths); $refused=@($Refused | Where-Object { $_ }); $count=[int]$Found.Files; $cloudOnly=[int]$Found.CloudOnly; $kept=[int]$Found.Kept; $keptAt=[string]$Found.KeptAt; $unknown=[int]$Found.Unknown
    # 5.28.6 (GitHub #37): files stored online only (OneDrive) have nothing on this PC to overwrite - said before asking.
    $list=(@($okPaths | Select-Object -First 8 | ForEach-Object { '  •  '+$_ }) -join "`n"); if($okPaths.Count -gt 8){ $list+=("`n  …and {0} more" -f ($okPaths.Count-8)) }
    $more=if($refused.Count){ "`n`nSkipped (YUMRAM never shreds these):`n"+($refused -join "`n") }else{''}
    if($cloudOnly){ $more+=("`n`n{0} of them {1} stored online only (OneDrive or another cloud): YUMRAM can only delete {2}, not overwrite {2} - there is nothing on this PC to overwrite." -f $cloudOnly,$(if($cloudOnly -eq 1){'is'}else{'are'}),$(if($cloudOnly -eq 1){'it'}else{'them'})) }
    if($kept){ $more+=("`n`n"+(Get-YumShredKeptText -Count $kept -Where $keptAt)) }
    if($Found.PSObject.Properties['Closed'] -and [int]$Found.Closed){ $more+=("`n`n"+(Get-YumShredClosedText -Count ([int]$Found.Closed) -Where ([string]$Found.ClosedAt))) }   # 5.29.3 (Q-060)
    $packed=$(if($Found.PSObject.Properties['Packed']){[int]$Found.Packed}else{0}); if($packed){ $more+=("`n`n"+(Get-YumShredPackedText -Count $packed -Ssd ([bool]$Found.Ssd))) }   # 5.29.3
    if($unknown){ $more+=("`n`n{0} of them {1} as {2}: Windows doesn't say whether the same file also has another name, and shredding it would destroy it there too." -f $unknown,$(if($unknown -eq 1){'stays'}else{'stay'}),$(if($unknown -eq 1){'it is'}else{'they are'})) }
    return ("Shred {0} file{1} ({2})?`n`n{3}{4}`n`nThere is no way back: shredded files are not in the Recycle Bin, and YUMRAM can't bring them back.{5} Copies in other places stay, for example in a backup, in OneDrive or in a Windows restore point." -f $count,$(if($count -eq 1){''}else{'s'}),(Format-YumBytes ([long]$Found.Bytes)),$list,$more,$(if($packed -or $cloudOnly -or $kept -or $unknown -or ($Found.PSObject.Properties['Closed'] -and [int]$Found.Closed)){''}else{' Recovery programs find only random data.'}))   # 5.29.3: only when it is true for every file
}

function Confirm-YumShred {
    param([string]$Text)
    return ([System.Windows.MessageBox]::Show($script:Yum.Window,$Text,'YUMRAM - Shredder',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Warning,[System.Windows.MessageBoxResult]::Cancel) -eq [System.Windows.MessageBoxResult]::OK)
}

function Invoke-YumShredAsked {
    # Asks (Cancel is the default), then shreds in the background and reports.
    param([string[]]$Paths,$Found,[string[]]$Refused=@())
    $count=[int]$Found.Files
    if(-not (Confirm-YumShred -Text (Get-YumShredQuestion -Paths $Paths -Found $Found -Refused $Refused))){ return }
    $script:Yum['ShredBusy']=$true
    try{ Show-YumToast -Text ('Shredding {0} file{1}…' -f $count,$(if($count -eq 1){''}else{'s'})) }catch{}
    Start-YumShredWork -Paths $Paths -Command 'Invoke-YumShred' -Then {
        param($r,$With)
        $script:Yum['ShredBusy']=$false
        if($null -eq $r){ Show-YumMessage -Message 'The shredder stopped before it finished. Files it had not reached are untouched - shred them again to finish.' -Title 'YUMRAM - Shredder' -Buttons 'OK' -Icon 'Error'; return }
        try{ Show-YumToast -Text ('Shredded {0} file{1}{2}' -f $r.Shredded,$(if($r.Shredded -eq 1){''}else{'s'}),$(if($r.PSObject.Properties['CloudOnly'] -and [int]$r.CloudOnly){', {0} online-only deleted' -f [int]$r.CloudOnly}else{''})+$(if([int]$r.Kept){', {0} kept under another name' -f [int]$r.Kept}else{''})+$(if([int]$r.Closed){' - not everything'}else{''})) }catch{}
        Show-YumMessage -Message ([string]$r.Message) -Title 'YUMRAM - Shredder' -Buttons 'OK' -Icon $(if($r.Failed -or [int]$r.Closed){'Warning'}else{'Information'})
    }
}

function Start-YumFreeSpaceWipeRun {
    # Wipe free space: pick a hard drive (a menu when there are several), say how long it takes, ask, run cipher /w in the
    # background and report. While it runs the same button stops it (and removes its fill folder).
    param($Button,[string]$Letter='')
    $title='YUMRAM - Wipe free space'
    $job=$script:Yum['WipeJob']
    if($job){
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Stop wiping the free space on {0}:?`n`nFiles deleted earlier may then still be recoverable. YUMRAM removes the space the wipe had filled." -f $job.Letter),$title,[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
        if($ans -eq [System.Windows.MessageBoxResult]::Yes){ $job.Stopped=$true; [void](Stop-YumFreeSpaceWipe -Process $job.Process -Letter $job.Letter) }
        return
    }
    $drives=@(Get-YumFreeSpaceWipeDrives)
    $ok=@($drives | Where-Object { -not $_.Refusal })
    if(-not $Letter){
        if(-not $ok.Count){
            $why=(@($drives | ForEach-Object { '  •  {0}: is {1}.' -f $_.Letter,$_.Refusal }) -join "`n")
            Show-YumMessage -Message ("No drive here needs a free-space wipe.`n`n{0}`n`nTo make particular files unrecoverable now, use Shred files." -f $why) -Title $title -Buttons 'OK' -Icon 'Information'; return
        }
        if($ok.Count -gt 1 -and $Button -is [System.Windows.FrameworkElement]){
            $menu=New-Object System.Windows.Controls.ContextMenu
            foreach($d in $drives){
                $mi=New-Object System.Windows.Controls.MenuItem
                $mi.Header=$(if($d.Refusal){ '{0}:  -  {1}' -f $d.Letter,$d.Refusal }else{ '{0}:  {1}  -  {2} free, about {3}' -f $d.Letter,$(if($d.Label){$d.Label}else{'hard drive'}),(Format-YumBytes $d.Free),(Format-YumDuration (Get-YumFreeSpaceWipeEstimate $d.Free)) })
                $mi.IsEnabled=(-not $d.Refusal); $mi.Tag=@{Letter=$d.Letter;Button=$Button}
                $mi.Add_Click({param($s2,$e2) try{ Start-YumFreeSpaceWipeRun -Button $s2.Tag.Button -Letter $s2.Tag.Letter }catch{ try{ Write-YumLogException -Context 'Free-space wipe failed' -Exception $_.Exception }catch{} } })
                [void]$menu.Items.Add($mi)
            }
            $menu.PlacementTarget=$Button; $menu.Placement='Bottom'; $menu.IsOpen=$true; return
        }
        $Letter=$ok[0].Letter
    }
    $d=@($ok | Where-Object { $_.Letter -eq $Letter.ToUpperInvariant() } | Select-Object -First 1)
    if(-not $d.Count){ return }
    $d=$d[0]
    $msg=("Wipe the free space on {0}: ({1} free)?`n`nWindows' own tool overwrites all free space three times, so recovery tools no longer find deleted files there. Pieces of very small files can stay, because Windows also keeps those in other places on the drive. Your files are not touched.`n`nIt takes about {2}. While it runs the drive fills up for a while, so save your work and don't copy big files to it. You can keep using the PC, and press the button again to stop." -f $d.Letter,(Format-YumBytes $d.Free),(Format-YumDuration (Get-YumFreeSpaceWipeEstimate $d.Free)))
    if([System.Windows.MessageBox]::Show($script:Yum.Window,$msg,$title,[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::OK){ return }
    Update-YumConfigValue -Name WipeDrive -Value ([string]$d.Letter)   # 5.29.3 (Q-080): remembered until the space is free again
    $proc=Start-YumFreeSpaceWipe -Letter $d.Letter
    $job=@{Process=$proc;Letter=$d.Letter;Started=(Get-Date);Stopped=$false;Button=$Button}
    $script:Yum['WipeJob']=$job
    try{ Write-YumLog ('Free-space wipe started on {0}: ({1} free)' -f $d.Letter,(Format-YumBytes $d.Free)) }catch{}
    try{ if($Button){ $Button.Content=('Stop wiping {0}:' -f $d.Letter) } }catch{}
    try{ Show-YumToast -Text ('Wiping the free space on {0}: - about {1}' -f $d.Letter,(Format-YumDuration (Get-YumFreeSpaceWipeEstimate $d.Free))) }catch{}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(2); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; $done=$true; try{ $done=$j.Process.HasExited }catch{}
        if(-not $done){ return }
        $s.Stop(); $script:Yum['WipeJob']=$null
        $code=-1; try{ $code=$j.Process.ExitCode }catch{}
        [void](Remove-YumFreeSpaceWipeLeftover -Letter $j.Letter)
        if(-not (Test-YumFreeSpaceWipeLeftover -Letter $j.Letter)){ Update-YumConfigValue -Name WipeDrive -Value '' }
        try{ $pg=$script:Yum.Pages['DiskCleanup']; $b=$(if($pg -and $pg.Window.Tag){ $pg.Window.Tag.Ui.Wipe }else{ $j.Button }); if($b){ $b.Content=[string][char]0xE75C+'  Wipe free space…' } }catch{}
        $mins=[int]((Get-Date)-$j.Started).TotalMinutes
        $text=$(if($j.Stopped){ 'Free-space wipe on {0}: stopped. The space it had filled is free again.' -f $j.Letter }elseif($code -eq 0){ 'Free space on {0}: wiped ({1} min). Pieces of very small deleted files can still be on the drive.' -f $j.Letter,$mins }else{ 'The free-space wipe on {0}: did not finish (Windows'' tool reported {1}). The space it had filled is free again; you can try again.' -f $j.Letter,$code })
        try{ Write-YumLog $text }catch{}
        try{ Show-YumToast -Text $text -Kind $(if($code -eq 0 -or $j.Stopped){'Ok'}else{'Warn'}) -Seconds 8 }catch{}
    })
    $t.Start()
}

function Stop-YumFreeSpaceWipeOnExit {
    # 5.29.3 (Q-080): YUMRAM is closing: Windows' tool stops with it and the space it had filled is free again.
    $j=$script:Yum['WipeJob']; if($null -eq $j){ return }
    $script:Yum['WipeJob']=$null; $j.Stopped=$true
    [void](Stop-YumFreeSpaceWipe -Process $j.Process -Letter $j.Letter)
    if(Test-YumFreeSpaceWipeLeftover -Letter $j.Letter){ try{ Write-YumLog ('The free-space wipe on {0}: stopped because YUMRAM closed; the space it had filled is freed at the next start.' -f $j.Letter) }catch{}; return }
    Update-YumConfigValue -Name WipeDrive -Value ''
    try{ Write-YumLog ('The free-space wipe on {0}: stopped because YUMRAM closed. The space it had filled is free again.' -f $j.Letter) }catch{}
}

function Confirm-YumExitWhileWiping {
    # Closing or restarting YUMRAM by hand ends a wipe that may have run for hours: asks first (No is the default).
    param([scriptblock]$Ask={ param($Text) [System.Windows.MessageBox]::Show($script:Yum.Window,$Text,'YUMRAM - Wipe free space',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question,[System.Windows.MessageBoxResult]::No) -eq [System.Windows.MessageBoxResult]::Yes })
    $j=$script:Yum['WipeJob']; if($null -eq $j){ return $true }
    return [bool](& $Ask ("YUMRAM is still wiping the free space on {0}:. If it closes now, the wipe stops, and files deleted earlier may still be recoverable.`n`nClose YUMRAM anyway?" -f $j.Letter))
}

function Invoke-YumShredRequests {
    # Called from the window timer: paths from the right-click "Shred with YUMRAM" (YUMRAM.exe --shred). Always asks.
    try{
        $req=Join-Path ([string]$script:Yum.ConfigDirectory) 'shred-request.txt'
        if(-not [IO.File]::Exists($req) -or $script:Yum['ShredBusy']){ return }
        $lines=@([IO.File]::ReadAllLines($req) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and ([IO.File]::Exists($_) -or [IO.Directory]::Exists($_)) } | Select-Object -Unique)
        Remove-Item -LiteralPath $req -Force -ErrorAction SilentlyContinue
        if(-not $lines.Count){ return }
        try{ Show-YumMainWindow }catch{}
        Start-YumShredRun -Paths ([string[]]$lines)
    }catch{ try{ Write-YumLogException -Context 'Right-click shred failed' -Exception $_.Exception }catch{} }
}

function Invoke-YumDiskAutoCleanIfDue {
    # Called from the UI timer. At most one check every 30 minutes; runs only when turned on and a week has passed.
    try{
        if(((Get-Date)-[datetime]$script:Yum['LastDiskAutoCheck']).TotalMinutes -lt 30){return}
        try{ if(Test-YumGameQuiet){ return } }catch{}   # 5.27.5: never while a game runs (checked again later)
        $script:Yum['LastDiskAutoCheck']=Get-Date
        if(-not (Test-YumDiskAutoCleanDue)){return}
        if([bool]$script:Yum['DiskAutoRunning']){return}
        $script:Yum['DiskAutoRunning']=$true
        $keys=@(Get-YumDiskJunkCategories | Where-Object { $_.Auto } | ForEach-Object { $_.Key })
        Start-YumDiskWork -State $null -Argument ([string[]]$keys) -Work { param($a) Invoke-YumDiskCleanup -Keys $a -Automatic } -Done {
            param($st,$res)
            $script:Yum['DiskAutoRunning']=$false
            $x=@($res)[0]
            if($null -ne $x -and [double]$x.Freed -gt 0){ try{ Show-YumTrayNotice -Title 'YUMRAM disk clean' -Text ('Weekly clean freed {0} of old temporary files and leftovers.' -f (Format-YumBytes $x.Freed)) }catch{} }
        }
    }catch{ $script:Yum['DiskAutoRunning']=$false }
}

#------------------------------------------------------------------ 5.28.4 (GitHub #21): leftovers of removed programs
# Moved here from the Uninstaller page: the Uninstaller is about installed programs; cleaning what programs removed
# earlier left behind is disk cleaning. Only ever started by the user - never part of the automatic weekly clean.
function Set-YumOrphanBusy {
    param([hashtable]$State,[bool]$Busy,[string]$Text='')
    $ui=$State.Ui; $State.Busy=$Busy
    $ui.BusyStrip.Visibility=$(if($Busy){'Visible'}else{'Collapsed'}); $ui.BusyText.Text=$Text
    $ui.Scan.IsEnabled=-not $Busy; $ui.Remove.IsEnabled=(-not $Busy -and @($State.Rows).Count -gt 0)
}

function Update-YumOrphanSummary {
    param([hashtable]$State)
    $rows=@($State.Rows); $tick=@($rows | Where-Object { [bool]$_.Ticked })
    $mb=Get-YumSum -Items $tick -Property SizeMB
    $State.Ui.Remove.IsEnabled=(-not $State.Busy -and $tick.Count -gt 0)
    $State.Ui.Remove.Content=$(if($tick.Count){ 'Remove {0} ticked{1}' -f $tick.Count,$(if($mb -gt 0){' ({0:N0} MB)' -f $mb}else{''}) }else{ 'Remove ticked' })
}

function Set-YumOrphanRows {
    param([hashtable]$State,$Rows)
    Add-YumLeftoverRowText -Rows $Rows
    foreach($r in @($Rows)){
        $who=switch([string]$r.Type){ 'Folder'{ [IO.Path]::GetFileName(([string]$r.Path).TrimEnd('\')) } 'Shortcut'{ [IO.Path]::GetFileNameWithoutExtension([string]$r.Path) } 'Task'{ [string]$r.TaskName } 'Startup'{ [string]$r.Value } default{ [IO.Path]::GetFileName([string]$r.Path) } }
        $r | Add-Member -NotePropertyName Who -NotePropertyValue ([string]$who) -Force
        # 5.28.5: "Safe to remove" is only what Set-YumLeftoverAutoFlags found clearly the program's and holding nothing
        # personal (Auto). It was "ticked", which put registry settings and ProgramData folders in the Safe group, where
        # the "may hold your files" question is skipped.
        if(-not $r.PSObject.Properties['Safe']){ $r | Add-Member -NotePropertyName Safe -NotePropertyValue ([bool]($r.PSObject.Properties['Auto'] -and $r.Auto)) -Force }
    }
    # 5.28.4 (like BCUninstaller and Pearcleaner): two labelled groups with their size, not ticked and unticked rows alone.
    # A row keeps its group when you tick or untick it, or when a removal fails.
    $safe=@($Rows | Where-Object { [bool]$_.Safe }); $check=@($Rows | Where-Object { -not [bool]$_.Safe })
    $gs=Get-YumLeftoverGroupName -Title 'SAFE TO REMOVE' -Rows $safe
    $gc=Get-YumLeftoverGroupName -Title 'CHECK FIRST - MAY HOLD YOUR SETTINGS, SAVES OR FILES' -Rows $check
    foreach($r in $safe){ $r | Add-Member -NotePropertyName Group -NotePropertyValue $gs -Force }
    foreach($r in $check){ $r | Add-Member -NotePropertyName Group -NotePropertyValue $gc -Force }
    $State.Rows=@($safe+$check)
    $State.Ui.Items.ItemsSource=$null; $State.Ui.Items.ItemsSource=@($State.Rows)
    try{ $v=[System.Windows.Data.CollectionViewSource]::GetDefaultView($State.Ui.Items.ItemsSource); if($null -ne $v -and $v.CanGroup){ $v.GroupDescriptions.Add((New-Object System.Windows.Data.PropertyGroupDescription 'Group')) } }catch{}
    Update-YumOrphanSummary -State $State
}

function Get-YumLeftoverGroupName {
    param([string]$Title,$Rows)
    $n=@($Rows).Count; $mb=Get-YumSum -Items $Rows -Property SizeMB
    return ('{0}   ({1} {2}{3})' -f $Title,$n,$(if($n -eq 1){'item'}else{'items'}),$(if($mb -ge 0.1){', {0:N1} MB' -f $mb}else{''}))
}

function Start-YumOrphanScan {
    param([hashtable]$State)
    if($State.Busy){ return }
    $State.Rows=@(); $State.Ui.Items.ItemsSource=$null; $State.Ui.OpenBackups.Visibility='Collapsed'
    Set-YumOrphanBusy -State $State -Busy $true -Text 'Checking what is still installed, running or starting with Windows…'
    $State.Ui.Summary.Text='Looking for what programs removed earlier left behind (about a minute)…'
    $State.Progress=[hashtable]::Synchronized(@{Total=0;Done=0;Current=''})
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$Progress) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; try{ $o=@(Find-YumOrphanLeftovers -Progress $Progress); if($o.Count){ Set-YumLeftoverAutoFlags -Rows $o }; $o }catch{ [pscustomobject]@{YumScanFailed=[string]$_.Exception.Message} } }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($State.Progress)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(400); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; $st=$j.State
        if(-not $j.Handle.IsCompleted){
            try{ $p=$st.Progress; if([int]$p.Total -gt 0){ $st.Ui.BusyBar.IsIndeterminate=$false; $st.Ui.BusyBar.Value=[Math]::Min(100,100*[int]$p.Done/[int]$p.Total) }; if([string]$p.Current){ $st.Ui.BusyText.Text=('Checking {0}…' -f $p.Current) } }catch{}
            return
        }
        $s.Stop()
        $rows=@(); $failed=$false; try{ $rows=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) }catch{ $failed=$true; try{Write-YumLogException -Context 'Leftover scan failed' -Exception $_.Exception}catch{} }; try{$j.Ps.Dispose()}catch{}
        # 5.28.8 (QA): a scan that failed is never "Nothing found".
        $bad=@($rows | Where-Object { $_.PSObject.Properties['YumScanFailed'] }); if($bad.Count){ $failed=$true; try{ Write-YumLog ('Leftover scan failed: {0}' -f [string]$bad[0].YumScanFailed) }catch{}; $rows=@($rows | Where-Object { -not $_.PSObject.Properties['YumScanFailed'] }) }
        Set-YumOrphanBusy -State $st -Busy $false
        Set-YumOrphanRows -State $st -Rows @($rows | Sort-Object -Property @{Expression={[bool]$_.Ticked};Descending=$true},@{Expression={[double]$_.SizeMB};Descending=$true})
        if($failed -and $rows.Count -eq 0){
            $st.Ui.Summary.Text='The leftover check could not finish this time, so YUMRAM shows nothing rather than guess. Press Find leftovers to try again.'
        } elseif($rows.Count -eq 0){
            $st.Ui.Summary.Text='Nothing found - programs removed earlier cleaned up after themselves.'
        } else {
            $mb=Get-YumSum -Items $rows -Property SizeMB
            $st.Ui.Summary.Text=('{0} things left by removed programs{1}. Ticked: safe - empty folders, and shortcuts, tasks and start-with-Windows entries whose program is gone. Unticked: settings folders (they can hold game saves or your own files) and program folders that still hold something, such as plug-ins another program uses - tick only what you recognise. Click a column title to sort.' -f $rows.Count,$(if($mb -gt 0){' ({0:N0} MB)' -f $mb}else{''}))
        }
        $st.Ui.Details.Text=$(if($failed){ 'Leftover scan: could not finish. Press it again to try once more.' }else{ 'Leftover scan: {0} found.' -f $rows.Count })
    })
    $t.Start()
}

function Start-YumOrphanRemoval {
    param([hashtable]$State)
    if($State.Busy){ return }
    $items=@($State.Rows | Where-Object { [bool]$_.Ticked })
    if($items.Count -eq 0){ $State.Ui.Details.Text='Nothing is ticked.'; return }
    # 5.28.4: no extra question for what YUMRAM marked safe - folders go to the Recycle Bin and entries are backed up
    # first, so it can be undone (Nielsen Norman Group: confirm only what matters). Only ticked "check first" items are
    # asked about, by name.
    $risky=@($items | Where-Object { -not [bool]$_.Safe })
    if($risky.Count){
        $nl=[Environment]::NewLine
        $names=(@($risky | Select-Object -First 3 | ForEach-Object { [string]$_.ShortPath }) -join $nl)
        $msg=('You ticked {0} that may hold your settings, saves or files:{1}{1}{2}{3}{1}{1}Folders go to the Recycle Bin and entries are backed up, so you can get them back. Remove {4}?' -f $(if($risky.Count -eq 1){'one'}else{'{0}' -f $risky.Count}),$nl,$names,$(if($risky.Count -gt 3){$nl+('and {0} more' -f ($risky.Count-3))}else{''}),$(if($risky.Count -eq 1){'it'}else{'them'}))
        $ans=[System.Windows.MessageBox]::Show($State.Window,$msg,'YUMRAM - Remove leftovers',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
        if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
    }
    Set-YumOrphanBusy -State $State -Busy $true -Text ('Removing {0} leftovers…' -f $items.Count)
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$I,$P) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; @(Remove-YumProgramLeftovers -Program $P -Items $I) }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($items).AddArgument($(if($null -ne $State['Program']){$State.Program}else{[pscustomobject]@{Name='Leftovers of removed programs';Version='';Publisher=''}}))
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $res=@(); try{ $res=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) }catch{ try{Write-YumLogException -Context 'Leftover removal failed' -Exception $_.Exception}catch{} }; try{$j.Ps.Dispose()}catch{}
        $st=$j.State
        $gone=@{}; $bad=@()
        foreach($r in $res){ if($r.Removed){ $gone[[string]$r.Path]=$true }else{ $bad+=$r } }
        # What was not removed stays in the list, unticked, with the reason.
        $left=@($st.Rows | Where-Object { -not $gone.ContainsKey([string]$_.Path) })
        foreach($r in $left){ foreach($b in $bad){ if([string]$b.Path -eq [string]$r.Path){ $r.Ticked=$false; $r.Note=('{0} - {1}' -f $r.Note,$b.Result) } } }
        Set-YumOrphanBusy -State $st -Busy $false
        Set-YumOrphanRows -State $st -Rows $left
        $st.RemovedCount=[int]$st['RemovedCount']+$gone.Count
        $what=Get-YumLeftoverReport -Done $res
        $st.Ui.Summary.Text=('Removed {0} of {1}{2}.{3} Folders and shortcuts are in the Recycle Bin.' -f $gone.Count,$res.Count,$(if($what){': '+$what}else{''}),$(if($bad.Count){' Not removed (still listed, with the reason): '+$bad.Count+'.'}else{''}))
        $st.Ui.OpenBackups.Visibility=$(if(@($res | Where-Object { $_.Type -in 'Registry','Task','Startup' -and $_.Removed }).Count){'Visible'}else{'Collapsed'})
        $st.Ui.Details.Text='The list of what was removed is in uninstall-last.txt in the YUMRAM folder.'
    })
    $t.Start()
}

function Show-YumLeftoverWindow {
    # One leftovers window for both uses (5.28.4, like Revo, Geek Uninstaller and IObit: its own step, never mixed with a
    # program's description). -Program: right after an uninstall - its rows are given, no scan. Without it: Disk
    # cleanup's "Leftovers of removed programs" (Find leftovers). Returns the window's state (RemovedCount, Rows).
    param($Program=$null,$Rows=@(),[string]$Summary='',[switch]$ShowBackups,[switch]$NoShow)
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Leftovers.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}; foreach($n in 'Heading','Intro','Scan','BusyStrip','BusyText','BusyBar','Summary','Items','Close','OpenBackups','Remove','Details'){ $ui[$n]=$window.FindName($n) }
        $state=@{Window=$window;Ui=$ui;Rows=@();Busy=$false;Progress=$null;SortBy='';SortDown=$false;Program=$Program;RemovedCount=0}
        foreach($c in 'Scan','Items','Close','OpenBackups','Remove'){ $ui[$c].Tag=$state }
        # Tick boxes: the row remembers the tick (the list reuses row visuals while scrolling).
        $ui.Items.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{
                $st=$s.Tag; $src=$e.OriginalSource
                if($src -is [System.Windows.Controls.CheckBox]){ foreach($r in @($st.Rows)){ if([string]$r.Path -eq [string]$src.Tag){ $r.Ticked=[bool]$src.IsChecked } }; Update-YumOrphanSummary -State $st; return }
                if($src -is [System.Windows.Controls.GridViewColumnHeader] -and [string]$src.Tag){
                    # Sort by a column; a second click reverses it. Size starts biggest first.
                    $k=[string]$src.Tag
                    if($st.SortBy -eq $k){ $st.SortDown=-not $st.SortDown }else{ $st.SortBy=$k; $st.SortDown=($k -eq 'SizeMB') }
                    $sorted=if($k -eq 'SizeMB'){ @($st.Rows | Sort-Object -Property @{Expression={[double]$_.SizeMB}} -Descending:$st.SortDown) }else{ @($st.Rows | Sort-Object -Property @{Expression={[string]$_.$k}} -Descending:$st.SortDown) }
                    Set-YumOrphanRows -State $st -Rows $sorted   # keeps the two groups
                }
            }catch{} })
        $ui.Scan.Add_Click({param($s,$e) try{ Start-YumOrphanScan -State $s.Tag }catch{ Write-YumLogException -Context 'Leftover scan failed' -Exception $_.Exception } })
        $ui.Remove.Add_Click({param($s,$e) try{ Start-YumOrphanRemoval -State $s.Tag }catch{ Write-YumLogException -Context 'Leftover removal failed' -Exception $_.Exception } })
        $ui.OpenBackups.Add_Click({param($s,$e) try{ Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList ('"{0}"' -f (Get-YumUninstallBackupDirectory)) }catch{} })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        if($null -ne $Program){
            $name=[string]$Program.Name
            $window.Title=('YUMRAM - What {0} left behind' -f $name)
            $ui.Heading.Text=('What {0} left behind' -f $name)
            $ui.Intro.Text='It is uninstalled. Nothing here is removed until you press Remove: folders and shortcuts go to the Recycle Bin, registry entries, tasks and start-with-Windows entries are backed up first.'
            $ui.Scan.Visibility='Collapsed'
            Set-YumOrphanRows -State $state -Rows @($Rows)
            $ui.Summary.Text=$Summary
            if($ShowBackups){ $ui.OpenBackups.Visibility='Visible' }
        }
        if($NoShow){ return $state }   # tests
        try{ if($null -ne $script:Yum.Window){ $window.Owner=$script:Yum.Window } }catch{}
        [void]$window.ShowDialog()
        return $state
}

function Show-YumOrphanLeftovers {
    try{ [void](Show-YumLeftoverWindow) }catch{ [void](Show-YumOpenProblem -What 'Leftovers of removed programs' -ErrorInfo $_ -Context 'Leftovers window failed' -OnRetry { Show-YumOrphanLeftovers }) }   # 5.28.9 (TODO 174)
}

# ------------------------------------------------------------------ 5.28.7: Find duplicates (its own window)
# The duplicate finder and tidy-up left the bottom of this page in 5.27.4 ("make it professional"). They are back as one
# "Find duplicates…" button that opens this window, like "Leftovers of removed programs". Core\Duplicates.ps1 does the work.

function Get-YumDuplicateWhereChoices {
    # "Your folders" first, then each fixed drive, then "Choose a folder…" (Kind Pick).
    $out=New-Object System.Collections.Generic.List[object]
    $out.Add([pscustomobject]@{Label='Your folders (Documents, Pictures and more)';Paths=@(Get-YumUserFolders);Kind='Mine'})
    foreach($d in @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })){
        $name=''; try{ $name=[string]$d.VolumeLabel }catch{}
        $out.Add([pscustomobject]@{Label=('Whole drive {0}{1}' -f $d.Name.TrimEnd('\'),$(if($name){' ('+$name+')'}else{''}));Paths=@($d.RootDirectory.FullName);Kind='Drive'})
    }
    $out.Add([pscustomobject]@{Label='Choose a folder…';Paths=@();Kind='Pick'})
    return $out.ToArray()
}

function Set-YumDupBusy {
    param([hashtable]$State,[bool]$Busy,[string]$Text='')
    $ui=$State.Ui; $State.Busy=$Busy
    $ui.BusyStrip.Visibility=$(if($Busy){'Visible'}else{'Collapsed'}); $ui.BusyText.Text=$Text
    $ui.BusyBar.IsIndeterminate=$true; $ui.Stop.IsEnabled=$true
    foreach($c in 'Scan','Mode','Where'){ $ui[$c].IsEnabled=-not $Busy }
    Update-YumDupSummary -State $State
}

function Update-YumDupSummary {
    # The Remove button says how many are ticked and how much space that frees.
    param([hashtable]$State)
    $tick=@($State.Rows | Where-Object { [bool]$_.Selected })
    $bytes=Get-YumSum -Items $tick -Property Size
    $State.Ui.Remove.IsEnabled=(-not $State.Busy -and $tick.Count -gt 0)
    $State.Ui.Remove.Content=$(if($tick.Count){ 'Move {0} ticked to the Recycle Bin{1}' -f $tick.Count,$(if($bytes -gt 0){' ({0})' -f (Format-YumBytes $bytes)}else{''}) }else{ 'Move ticked to the Recycle Bin' })
}

function Set-YumDupRows {
    # Shows rows grouped by their Group (each row carries its group's heading in GroupName).
    param([hashtable]$State,$Rows)
    $State.Rows=@($Rows)
    $State.Ui.Items.ItemsSource=$null; $State.Ui.Items.ItemsSource=@($State.Rows)
    try{ $v=[System.Windows.Data.CollectionViewSource]::GetDefaultView($State.Ui.Items.ItemsSource); if($null -ne $v -and $v.CanGroup){ $v.GroupDescriptions.Add((New-Object System.Windows.Data.PropertyGroupDescription 'Group')) } }catch{}
    Update-YumDupSummary -State $State
}

function ConvertTo-YumTidyRows {
    # Empty folders and broken shortcuts in two groups, all ticked (they go to the Recycle Bin, so it can be undone).
    param($Items)
    $empty=@($Items | Where-Object { $_.Kind -eq 'Empty folder' }); $broken=@($Items | Where-Object { $_.Kind -ne 'Empty folder' })
    $out=New-Object System.Collections.Generic.List[object]
    foreach($set in @(@{Rows=$empty;Group='1';Head=('EMPTY FOLDERS - {0}  (nothing inside, not even in their sub-folders)' -f $empty.Count)},@{Rows=$broken;Group='2';Head=('BROKEN SHORTCUTS - {0}  (on the desktop and Start menu, pointing to something that is gone)' -f $broken.Count)})){
        foreach($r in $set.Rows){ $out.Add([pscustomobject]@{Group=$set.Group;GroupName=$set.Head;Kind=[string]$r.Kind;Key=[string]$r.Path;Path=[string]$r.Path;Name=[string]$r.Name;Folder=[string]$r.Folder;Modified=[string]$r.Modified;Size=[long]0;SizeText='';Keep=$false;Selected=$true;Pickable=$true;Note=[string]$r.Detail}) }
    }
    return $out.ToArray()
}

function Update-YumDupGroupsAfterRemoval {
    # After a removal: drop rows that are gone, groups with one file left, and refresh each heading.
    param($Rows)
    $left=@($Rows | Where-Object { [IO.File]::Exists([string]$_.Path) -or [IO.Directory]::Exists([string]$_.Path) })
    $out=New-Object System.Collections.Generic.List[object]
    foreach($g in @($left | Group-Object Group)){
        $rs=@($g.Group); if($rs.Count -lt 2){ continue }
        $size=[double]$rs[0].Size
        $head=('{0} copies of {1}  -  {2} each  -  {3} can be freed' -f $rs.Count,[string]$rs[0].Name,(Format-YumBytes $size),(Format-YumBytes ($size*($rs.Count-1))))
        foreach($r in $rs){ $r.GroupName=$head; $out.Add($r) }
    }
    return $out.ToArray()
}

function Start-YumDupScan {
    param([hashtable]$State)
    if($State.Busy){ return }
    $ui=$State.Ui
    $mode=[string]$ui.Mode.SelectedItem.Tag
    $where=$null; if($null -ne $ui.Where.SelectedItem){ $where=$ui.Where.SelectedItem.Tag }
    $paths=@(); if($null -ne $where){ $paths=@(Get-YumDistinctRoots -Path @($where.Paths)) }
    if($paths.Count -eq 0){ $ui.Summary.Text='That folder is not there any more - choose another one.'; return }
    $State.Mode=$mode; $State.Stopped=$false
    Set-YumDupRows -State $State -Rows @()
    Set-YumDupBusy -State $State -Busy $true -Text $(if($mode -eq 'Tidy'){'Looking for empty folders…'}else{'Listing files…'})
    $ui.Summary.Text=$(if($mode -eq 'Tidy'){'Looking for empty folders and broken shortcuts…'}else{'Looking for copies of the same file. Big folders can take a few minutes - you can press Stop at any time and see what was found so far.'})
    $ui.Details.Text=''
    $State.Shared=[hashtable]::Synchronized(@{Phase='';Files=0;Total=0;Done=0;Groups=0;Cancel=$false})
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$Sh,[string]$Mode,[string[]]$Paths) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\Duplicates.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Y
        if($Mode -eq 'Tidy'){
            foreach($p in $Paths){ if($Sh['Cancel']){ break }; @(Find-YumEmptyFolders -Path $p -Shared $Sh) }
            if(-not $Sh['Cancel']){ $Sh.Phase='Shortcuts'; @(Find-YumBrokenShortcuts) }
        } else {
            @(Find-YumDuplicateFiles -Path $Paths -Shared $Sh)
        }
    }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($State.Shared).AddArgument($mode).AddArgument([string[]]$paths)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(400); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; $st=$j.State; $sh=$st.Shared
        if(-not $j.Handle.IsCompleted){
            try{
                if($sh['Cancel']){ $st.Ui.BusyText.Text='Stopping…'; return }
                if($st.Mode -eq 'Tidy'){
                    $st.Ui.BusyText.Text=$(if([string]$sh.Phase -eq 'Shortcuts'){'Checking desktop and Start menu shortcuts…'}else{'Looking for empty folders… {0:N0} folders checked' -f [int]$sh.Files})
                } elseif([string]$sh.Phase -eq 'Comparing files'){
                    if([int]$sh.Total -gt 0){ $st.Ui.BusyBar.IsIndeterminate=$false; $st.Ui.BusyBar.Value=[Math]::Min(100,100*[int]$sh.Done/[int]$sh.Total) }
                    $st.Ui.BusyText.Text=('Comparing files of the same size… {0:N0} of {1:N0} checked - {2:N0} with copies so far' -f [int]$sh.Done,[int]$sh.Total,[int]$sh.Groups)
                } else {
                    $st.Ui.BusyText.Text=('Listing files… {0:N0} found' -f [int]$sh.Files)
                }
            }catch{}
            return
        }
        $s.Stop()
        $res=@(); try{ $res=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) }catch{ try{Write-YumLogException -Context 'Duplicate search failed' -Exception $_.Exception}catch{}; $st.Ui.Details.Text=('The search stopped. {0}' -f (ConvertTo-YumPlainError $_)) }; try{$j.Ps.Dispose()}catch{}
        $stopped=[bool]$sh['Cancel']; $st.Stopped=$stopped
        $first=$(if($stopped){'Stopped - this is what was found so far. '}else{''})
        if($st.Mode -eq 'Tidy'){
            $rows=@(ConvertTo-YumTidyRows -Items $res)
            Set-YumDupBusy -State $st -Busy $false
            Set-YumDupRows -State $st -Rows $rows
            $st.Ui.Summary.Text=$(if($rows.Count -eq 0){ $first+'Nothing to tidy - no empty folders or broken shortcuts.' }else{ $first+('{0} found, all ticked. They go to the Recycle Bin, so you can get any of them back. Untick what you want to keep, then press Move ticked to the Recycle Bin.' -f $rows.Count) })
        } else {
            $rows=@(ConvertTo-YumDuplicateRows -Groups $res)
            Set-YumDupBusy -State $st -Busy $false
            Set-YumDupRows -State $st -Rows $rows
            if($rows.Count -eq 0){
                $st.Ui.Summary.Text=$first+$(if($stopped){'No copies found before you stopped.'}else{'No duplicate files - every file of 1 MB or more here is the only one of its kind.'})
            } else {
                $waste=0.0; foreach($g in $res){ $waste+=[double]$g.Wasted }
                $prog=@($rows | Where-Object { [bool]$_.Program -and -not [bool]$_.Keep }).Count
                $st.Ui.Summary.Text=$first+('{0} {1} copies - the extra copies use {2}. The oldest copy of each file is not ticked, so it stays; the newer copies are ticked{3}. Untick any copy you want to keep, then press Move ticked to the Recycle Bin.' -f $res.Count,$(if($res.Count -eq 1){'file has'}else{'files have'}),(Format-YumBytes $waste),$(if($prog){' - except program files (.exe, .dll and the like), which a program may need'}else{''}))
            }
        }
    })
    $t.Start()
}

function Start-YumDupRemoval {
    param([hashtable]$State)
    if($State.Busy){ return }
    $items=@($State.Rows | Where-Object { [bool]$_.Selected })
    if($items.Count -eq 0){ $State.Ui.Details.Text='Nothing is ticked.'; return }
    $nl=[Environment]::NewLine
    if($State.Mode -eq 'Tidy'){
        $msg=('Move {0} empty folders and broken shortcuts to the Recycle Bin?{1}{1}You can get any of them back from the Recycle Bin.' -f $items.Count,$nl)
    } else {
        $msg=('Move {0} copies ({1}) to the Recycle Bin?{2}{2}One copy of every file stays where it is, and you can get these back from the Recycle Bin.' -f $items.Count,(Format-YumBytes (Get-YumSum -Items $items -Property Size)),$nl)
        $room=Get-YumRecycleBinNote -Items $items; if($room){ $msg+=($nl+$nl+$room) }   # 5.29.3 (Q-051)
    }
    if($State.Window.IsVisible){
        $ans=[System.Windows.MessageBox]::Show($State.Window,$msg,'YUMRAM - Find duplicates',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
        if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
    }
    Set-YumDupBusy -State $State -Busy $true -Text ('Moving {0} to the Recycle Bin…' -f $items.Count)
    $State.Ui.Stop.IsEnabled=$false
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,[string]$Mode,$Rows) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\TypeCache.ps1','Core\Logging.ps1','Core\Config.ps1','Core\Duplicates.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Y
        if($Mode -eq 'Tidy'){ Remove-YumTidyItems -Rows $Rows }else{ Remove-YumDuplicateCopies -Rows $Rows }
    }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument([string]$State.Mode).AddArgument(@($State.Rows))
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $st=$j.State; $res=$null
        try{ $res=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) | Select-Object -Last 1 }catch{ try{Write-YumLogException -Context 'Duplicate removal failed' -Exception $_.Exception}catch{}; $st.Ui.Details.Text=('Removal stopped. {0}' -f (ConvertTo-YumPlainError $_)) }; try{$j.Ps.Dispose()}catch{}
        Set-YumDupBusy -State $st -Busy $false
        if($st.Mode -eq 'Tidy'){
            Set-YumDupRows -State $st -Rows @(ConvertTo-YumTidyRows -Items @($st.Rows | Where-Object { [IO.File]::Exists([string]$_.Path) -or [IO.Directory]::Exists([string]$_.Path) } | ForEach-Object { [pscustomobject]@{Kind=$_.Kind;Path=$_.Path;Name=$_.Name;Folder=$_.Folder;Detail=$_.Note;Modified=$_.Modified} }))
        } else {
            Set-YumDupRows -State $st -Rows @(Update-YumDupGroupsAfterRemoval -Rows $st.Rows)
        }
        if($null -ne $res){
            $failed=@($res.Failed)
            $st.RemovedCount=[int]$st['RemovedCount']+[int]$res.Removed
            $freed=$(if($res.PSObject.Properties['Freed'] -and [double]$res.Freed -gt 0){' - {0} freed' -f (Format-YumBytes ([double]$res.Freed))}else{''})
            $st.Ui.Summary.Text=('Moved {0} to the Recycle Bin{1}.{2}' -f [int]$res.Removed,$freed,$(if($failed.Count){' Not moved: {0} (see below).' -f $failed.Count}else{' Empty the Recycle Bin when you are sure you do not need them.'}))
            $st.Ui.Details.Text=$(if($failed.Count){ (@($failed | Select-Object -First 3) -join '; ')+$(if($failed.Count -gt 3){'; and {0} more' -f ($failed.Count-3)}else{''}) }else{''})
        }
    })
    $t.Start()
}

function Show-YumDuplicatesWindow {
    # Returns the window's state (Rows, Mode, RemovedCount). -NoShow: tests.
    param([switch]$NoShow)
    [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Duplicates.xaml')
    $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $ui=@{}; foreach($n in 'Heading','Intro','Scan','Mode','Where','BusyStrip','BusyText','BusyBar','Stop','Summary','Items','Close','Remove','Details'){ $ui[$n]=$window.FindName($n) }
    $state=@{Window=$window;Ui=$ui;Rows=@();Busy=$false;Shared=$null;Mode='Dup';Stopped=$false;RemovedCount=0;LastWhere=0;Picking=$false}
    foreach($c in 'Scan','Mode','Where','Stop','Items','Close','Remove'){ $ui[$c].Tag=$state }
    $window.Tag=$state
    foreach($c in @(Get-YumDuplicateWhereChoices)){ $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=[string]$c.Label; $it.Tag=$c; [void]$ui.Where.Items.Add($it) }
    $ui.Where.SelectedIndex=0
    # "Choose a folder…": pick one, and it is added to the list (and chosen).
    $ui.Where.Add_SelectionChanged({param($s,$e)
        $st=$s.Tag; if($st.Picking){ return }
        $c=$null; if($null -ne $s.SelectedItem){ $c=$s.SelectedItem.Tag }; if($null -eq $c){ return }
        if([string]$c.Kind -ne 'Pick'){ $st.LastWhere=$s.SelectedIndex; return }
        # The folder dialog opens once the list has closed (not in the middle of the choice).
        $st.Picking=$true
        $box=$s
        $act={
            $st=$box.Tag
            try{
                Add-Type -AssemblyName System.Windows.Forms
                $dlg=New-Object System.Windows.Forms.FolderBrowserDialog; $dlg.Description='Choose a folder for YUMRAM to search'; $dlg.ShowNewFolderButton=$false
                if($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath){
                    $at=$box.Items.Count-1; $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=$dlg.SelectedPath; $it.Tag=[pscustomobject]@{Label=$dlg.SelectedPath;Paths=@($dlg.SelectedPath);Kind='Folder'}
                    $box.Items.Insert($at,$it)
                    $box.SelectedIndex=$at; $st.LastWhere=$at
                } else { $box.SelectedIndex=$st.LastWhere }
            }catch{ try{ $box.SelectedIndex=$st.LastWhere }catch{} }
            finally{ $st.Picking=$false }
        }.GetNewClosure()
        [void]$s.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background,[Action]$act)
    })
    $ui.Mode.Add_SelectionChanged({param($s,$e)
        $st=$s.Tag; if($st.Busy){ return }
        $tidy=([string]$s.SelectedItem.Tag -eq 'Tidy')
        Set-YumDupRows -State $st -Rows @(); $st.Ui.Details.Text=''
        $st.Ui.Intro.Text=$(if($tidy){'Finds empty folders - nothing inside, not even in their sub-folders - and desktop or Start menu shortcuts whose program is gone. Program and app-data folders are never offered.'}else{'Finds true copies of your files - the same content, whatever the name - so you can free the space. One copy of every file always stays. Windows and program folders are never searched.'})
        $st.Ui.Summary.Text='Press Search to look. Nothing is removed until you choose.'
    })
    # Tick boxes: the row remembers the tick (the list reuses row visuals while scrolling).
    $ui.Items.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
        try{
            $st=$s.Tag; $src=$e.OriginalSource
            if($src -is [System.Windows.Controls.CheckBox]){ foreach($r in @($st.Rows)){ if([string]$r.Path -eq [string]$src.Tag){ $r.Selected=[bool]$src.IsChecked } }; Update-YumDupSummary -State $st }
        }catch{} })
    $ui.Scan.Add_Click({param($s,$e) try{ Start-YumDupScan -State $s.Tag }catch{ Write-YumLogException -Context 'Duplicate search failed' -Exception $_.Exception; $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
    $ui.Stop.Add_Click({param($s,$e) try{ $sh=$s.Tag.Shared; if($null -ne $sh){ $sh.Cancel=$true }; $s.IsEnabled=$false }catch{} })
    $ui.Remove.Add_Click({param($s,$e) try{ Start-YumDupRemoval -State $s.Tag }catch{ Write-YumLogException -Context 'Duplicate removal failed' -Exception $_.Exception; $s.Tag.Ui.Details.Text=(ConvertTo-YumPlainError $_) } })
    $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
    # Closing the window stops a search that is still running.
    $window.Add_Closed({param($s,$e) try{ $sh=$s.Tag.Shared; if($null -ne $sh){ $sh.Cancel=$true } }catch{} })
    if($NoShow){ return $state }   # tests
    try{ if($null -ne $script:Yum.Window){ $window.Owner=$script:Yum.Window } }catch{}
    try{ Set-YumListFill -Root $window }catch{}   # 5.28.9: the columns fit the smallest window; the file column takes the room a wider one adds
    [void]$window.ShowDialog()
    return $state
}

function Show-YumDuplicateFinder {
    try{ [void](Show-YumDuplicatesWindow) }catch{ [void](Show-YumOpenProblem -What 'Find duplicates' -ErrorInfo $_ -Context 'Find duplicates window failed' -OnRetry { Show-YumDuplicateFinder }) }   # 5.28.9 (TODO 174)
}
