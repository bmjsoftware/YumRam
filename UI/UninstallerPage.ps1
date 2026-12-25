#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.17.0: Uninstall programs page (Core\Uninstaller.ps1 does the work). Hosted in the main window like the other pages.

function ConvertTo-YumUninstallRow {
    param($P)
    $sub=@()
    if([string]$P.Publisher){ $sub+=[string]$P.Publisher }
    if([string]$P.Version){ $sub+=('version {0}' -f $P.Version) }
    if([string]$P.Kind -eq 'Store'){ $sub+='Store app' } elseif([string]$P.Kind -eq 'Unlisted'){ $sub+='not in Windows'' list' } elseif([string]$P.Scope -eq 'All users'){ $sub+='all users' }
    $size=if($null -ne $P.SizeMB -and [double]$P.SizeMB -gt 0){ if([double]$P.SizeMB -ge 1024){'{0:N1} GB' -f ([double]$P.SizeMB/1024)}else{'{0:N0} MB' -f [double]$P.SizeMB} }else{'—'}
    $date=if($null -ne $P.InstallDate){ ([datetime]$P.InstallDate).ToString('yyyy-MM-dd') }else{'—'}
    $P | Add-Member -NotePropertyName SubTitle -NotePropertyValue ($sub -join '  •  ') -Force
    $P | Add-Member -NotePropertyName SizeText -NotePropertyValue $size -Force
    $P | Add-Member -NotePropertyName DateText -NotePropertyValue $date -Force
    return $P
}

function Update-YumUninstallList {
    param([hashtable]$State,[string]$KeepKey='')
    $ui=$State.Ui
    $q=([string]$ui.Search.Text).Trim()
    $rows=@($State.All | Where-Object { $null -ne $_ })
    if($q){ $rows=@($rows | Where-Object { ([string]$_.Name -like "*$q*") -or ([string]$_.Publisher -like "*$q*") }) }
    $sort=[string]$ui.SortBy.SelectedItem.Tag
    # (wrapped in @(): a switch that sorts zero rows would give $null, not an empty list)
    $rows=@(switch($sort){
        'Name' { @($rows | Sort-Object Name) }
        'Date' { @($rows | Sort-Object @{Expression={ if($null -eq $_.InstallDate){[datetime]::MinValue}else{[datetime]$_.InstallDate} };Descending=$true},Name) }
        default{ @($rows | Sort-Object @{Expression={ if($null -eq $_.SizeMB){-1}else{[double]$_.SizeMB} };Descending=$true},Name) }
    })
    $State.Shown=$rows
    $ui.Items.ItemsSource=$null
    $ui.Items.ItemsSource=$rows
    $all=@($State.All)
    $ui.SumCount.Text=('{0}' -f $all.Count)
    $mb=Get-YumSum -Items $all -Property SizeMB
    $ui.SumSize.Text=if($mb -ge 1024){'{0:N1} GB' -f ($mb/1024)}else{'{0:N0} MB' -f $mb}
    # Desktop programs only: for Store apps Windows reports the date of their last automatic update.
    $ui.SumRecent.Text=('{0}' -f @($all | Where-Object { $_.Kind -ne 'Store' -and $null -ne $_.InstallDate -and ((Get-Date)-[datetime]$_.InstallDate).TotalDays -le 30 }).Count)
    $big=@($all | Where-Object { $null -ne $_.SizeMB } | Sort-Object { -[double]$_.SizeMB } | Select-Object -First 1)
    $ui.SumBiggest.Text=if($big.Count){ '{0} ({1})' -f $big[0].Name,(ConvertTo-YumUninstallRow $big[0]).SizeText }else{'--'}
    if($KeepKey){ foreach($r in $rows){ if(('{0}|{1}' -f $r.Name,$r.RegistryPath) -eq $KeepKey){ $ui.Items.SelectedItem=$r; break } } }
    $stores=@($all | Where-Object { $_.Kind -eq 'Store' }).Count; $unl=@($all | Where-Object { $_.Kind -eq 'Unlisted' }).Count
    $unlText=if($unl){' and {0} not in Windows'' list' -f $unl}else{''}
    $matchText=if($q){' • {0} match "{1}"' -f $rows.Count,$q}else{''}
    if(-not $State.Busy){ $ui.Details.Text=('{0} desktop programs, {1} Store apps{2}{3} • sizes come from Windows (some programs do not report one) • checked {4:T}' -f ($all.Count-$stores-$unl),$stores,$unlText,$matchText,(Get-Date)) }
    Update-YumUninstallExplanation -State $State
}

function Start-YumUninstallLoad {
    # Desktop programs at once (~0.2 s); Store apps from a background read, then merged in. 5.24.0: then programs that
    # Windows does not list (found through their shortcuts; measuring their folders takes a few seconds) from a
    # second background read, so the Store apps are not held up.
    param([hashtable]$State,[string]$KeepKey='')
    $State.All=@(Get-YumInstalledPrograms | ForEach-Object { ConvertTo-YumUninstallRow $_ })
    Update-YumUninstallList -State $State -KeepKey $KeepKey
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root) try{ [void][YumRamBackground]::Enter() }catch{}; . (Join-Path $Root 'Core\Uninstaller.ps1'); @(Get-YumStoreApps) }).AddArgument([string]$script:Yum.Root)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Keep=$KeepKey}
    $State.StoreLoading=$true
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(250); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $store=@(); try{ $store=@($j.Ps.EndInvoke($j.Handle)) }catch{}; try{$j.Ps.Dispose()}catch{}
        $st=$j.State; $st.StoreLoading=$false
        $st.All=@(@($st.All | Where-Object { $_.Kind -notin 'Store','Unlisted' })+@($store | Where-Object { $null -ne $_ } | ForEach-Object { ConvertTo-YumUninstallRow $_ }))
        try{ Update-YumUninstallList -State $st -KeepKey ([string]$j.Keep) }catch{}
        try{ Start-YumUnlistedLoad -State $st -KeepKey ([string]$j.Keep) }catch{}
    })
    $t.Start()
}

function Start-YumUnlistedLoad {
    param([hashtable]$State,[string]$KeepKey='')
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Registered) try{ [void][YumRamBackground]::Enter() }catch{}; . (Join-Path $Root 'Core\Uninstaller.ps1'); @(Get-YumUnlistedPrograms -Registered @($Registered)) }).AddArgument([string]$script:Yum.Root).AddArgument(@($State.All))
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Keep=$KeepKey}
    $State.UnlistedLoading=$true
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(400); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $un=@(); try{ $un=@($j.Ps.EndInvoke($j.Handle)) }catch{}; try{$j.Ps.Dispose()}catch{}
        $st=$j.State; $st.UnlistedLoading=$false
        $st.All=@(@($st.All | Where-Object { $_.Kind -ne 'Unlisted' })+@($un | Where-Object { $null -ne $_ } | ForEach-Object { ConvertTo-YumUninstallRow $_ }))
        $sel=$st.Ui.Items.SelectedItem; $keep=if($sel){ '{0}|{1}' -f $sel.Name,$sel.RegistryPath }else{ [string]$j.Keep }
        try{ Update-YumUninstallList -State $st -KeepKey $keep }catch{}
    })
    $t.Start()
}

function Update-YumUninstallExplanation {
    param([hashtable]$State)
    $ui=$State.Ui
    if($State.Busy){ return }
    $p=$ui.Items.SelectedItem
    if($null -eq $p){
        $ui.ExplainTitle.Text='Click a program'; $ui.ExplainSub.Text=''
        $ui.ExplainAdvice.Text='Pick a program to see what it is, how much space it uses, and to uninstall it. YUMRAM runs its own uninstaller and then cleans up what it leaves behind.'
        $ui.ExplainBody.Visibility='Collapsed'; return
    }
    $ui.ExplainBody.Visibility='Visible'
    $ui.ExplainTitle.Text=[string]$p.Name
    $ui.ExplainSub.Text=[string]$p.SubTitle
    $extra=@()
    if([string]$p.SizeText -ne '—'){ $extra+=('Uses {0}.' -f $p.SizeText) }
    if([string]$p.DateText -ne '—'){ $extra+=('Installed {0}.' -f $p.DateText) }
    # 5.18.1: what it is, in plain words (offline, instant), then our advice.
    if(-not ($p.PSObject.Properties['DescText'])){ $d=''; try{ $d=Get-YumProgramDescription -Program $p }catch{}; $p | Add-Member -NotePropertyName DescText -NotePropertyValue $d -Force }
    $nl=[Environment]::NewLine
    $ui.ExplainAdvice.Text=('{0}{1}{1}Our advice: {2}{3}' -f [string]$p.DescText,$nl,([string]$p.Why),$(if($extra.Count){$nl+$nl+($extra -join ' ')}else{''}))
    $ui.OnlineText.Visibility='Collapsed'; $ui.OnlineSource.Visibility='Collapsed'; $ui.LookUp.IsEnabled=$true
    $loc=[string]$p.InstallLocation
    $ui.ExplainPath.Text=if($loc){$loc}elseif([string]$p.UninstallString){'Its uninstaller: '+[string]$p.UninstallString}else{'Windows did not record where it is installed.'}
    $ui.OpenLocation.IsEnabled=($loc -and [IO.Directory]::Exists($loc))
    $isSelf=([string]$p.Name -match '^(?i)YUMRAM')
    $ui.Uninstall.IsEnabled=-not $isSelf
    $broken=($p.PSObject.Properties['Broken'] -and [bool]$p.Broken)
    $unlisted=([string]$p.Kind -eq 'Unlisted')
    $ui.Uninstall.Content=if($broken){'Clean up broken entry…'}elseif($unlisted){'Remove (forced)…'}else{'Uninstall…'}
    $ui.Uninstall.ToolTip=if($unlisted){'Not in Windows'' installed-programs list. YUMRAM finds its folder, shortcuts and settings and shows them before removing anything (files to the Recycle Bin, registry backed up).'}elseif($broken){'The program is already gone. Removes its entry from the list (backed up first) and anything it left behind - you see everything before it is removed.'}elseif($isSelf){'Uninstall YUMRAM from Settings > Apps (YUMRAM cannot remove itself while it runs).'}elseif([string]$p.Kind -eq 'Store'){'Removes this Store app.'}else{'Runs this program''s own uninstaller, then looks for what it left behind.'}
}

function Set-YumUninstallBusy {
    param([hashtable]$State,[bool]$Busy,[string]$Text='')
    $State.Busy=$Busy
    foreach($n in 'Reload','Search','SortBy'){ try{ $State.Ui[$n].IsEnabled=-not $Busy }catch{} }
    # 5.18.0 (user: "when you uninstall, it whites out the others - blur, opacity or grey"): the list is not disabled
    # any more (Windows paints disabled lists washed-out white); it is dimmed and ignores clicks while YUMRAM works.
    try{ $State.Ui.Items.IsHitTestVisible=-not $Busy; $State.Ui.Items.Focusable=-not $Busy; $State.Ui.Items.Opacity=$(if($Busy){0.45}else{1.0}) }catch{}
    if($Text){ $State.Ui.Details.Text=$Text }
    # 5.27.3 (user: "i like this one … swap the one for uninstall page"): the Disk cleanup progress strip above the list.
    if($Busy){
        if(-not [bool]$State['BusySince']){ $State.BusySince=[DateTime]::Now }
        if($Text){ $State.BusyLabel=$Text }
        if($null -eq $State['BusyTimer']){
            $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(500); $t.Tag=$State
            $t.Add_Tick({ param($s,$e) try{ Update-YumUninstallStrip -State $s.Tag }catch{} }); $State.BusyTimer=$t
        }
        $State.BusyTimer.Start()
    } else {
        if($null -ne $State['BusyTimer']){ $State.BusyTimer.Stop() }
        $State.BusySince=$null; $State.BusyProgress=$null
    }
    Update-YumUninstallStrip -State $State
}

function Update-YumUninstallStrip {
    param([hashtable]$State)
    $ui=$State.Ui; if($null -eq $ui['BusyStrip']){ return }
    if(-not [bool]$State.Busy){ $ui.BusyStrip.Visibility='Collapsed'; $ui.BusyBar.IsIndeterminate=$false; return }
    $ui.BusyStrip.Visibility='Visible'
    $secs=0; try{ $secs=[int]([DateTime]::Now-[datetime]$State.BusySince).TotalSeconds }catch{}
    $time=if($secs -ge 60){'{0}:{1:00}' -f [int][math]::Floor($secs/60),($secs%60)}else{'{0} s' -f $secs}
    $p=$State['BusyProgress']
    if($null -ne $p -and [int]$p.Total -gt 0){
        # Real steps (the leftover search): which part, how many of how many.
        $tot=[int]$p.Total; $done=[math]::Min($tot,[int]$p.Done)
        $ui.BusyBar.IsIndeterminate=$false; $ui.BusyBar.Value=[math]::Min(99,100*($done+0.3)/$tot)
        $ui.BusyText.Text=('Checking {0}…' -f [string]$p.Current)
        $ui.BusyCount.Text=('{0} of {1}  •  {2}' -f $done,$tot,$time)
    } else {
        # A program's own uninstaller or a restore point: no steps to count, so a moving band and the time so far.
        $ui.BusyBar.IsIndeterminate=$true
        $ui.BusyText.Text=[string]$State['BusyLabel']
        $ui.BusyCount.Text=$time
    }
}

function Get-YumUninstallQuestion {
    # The question before an uninstall, as parameters for Show-YumConfirmOption. Store apps: WORDS-QUESTIONS-5293-QA, part 3.
    param($Program)
    $store=([string]$Program.Kind -eq 'Store'); $careful=([string]$Program.Advice -eq 'Careful')
    $note='Only once it is really gone: its program folder, shortcuts, start-with-Windows entries and list entry. Folders go to the Recycle Bin, entries are backed up.'
    $q=@{Option='Also remove the safe leftovers it leaves behind'}
    if($store){
        $q.Heading='Remove the Store app "{0}"?' -f $Program.Name; $q.Title=$q.Heading; $q.OkText='Remove'; $q.CancelText='Cancel'; $q.Warning=$true; $q.DefaultCancel=$true; $q.PlainOk=$true; $q.OptionNote=$note
        $q.Message='Windows deletes everything that is saved inside this app together with it, such as notes, projects or game progress that isn''t saved online. You can install the app again if the Microsoft Store still offers it, but without what was saved in it.'
    }else{
        $q.Heading='Uninstall "{0}"?' -f $Program.Name; $q.Title='YUMRAM - Uninstall'; $q.OkText='Uninstall'; $q.Warning=$careful
        $q.OptionNote=$note+' Its settings and anything that may be yours (saves, documents) are listed for you to decide.'
        $q.Message='Its own uninstaller opens now - follow its steps (Windows may ask for permission). YUMRAM waits until Windows no longer lists it. If you cancel the uninstaller, nothing else happens.'
    }
    if($careful){ $q.Message+="`n`nCareful: $($Program.Why)" }
    return $q
}

function Start-YumUninstallFlow {
    # Confirm -> start its own uninstaller -> wait until Windows no longer lists it -> look for leftovers.
    param([hashtable]$State)
    $ui=$State.Ui; $p=$ui.Items.SelectedItem; if($null -eq $p){return}
    $State.AutoLeftovers=$false
    # 5.18.0: a broken entry (the program is already gone) has no uninstaller to run - go straight to its leftovers,
    # which include the entry itself (backed up to a .reg file before removal). Like Geek's / Revo's forced removal.
    if($p.PSObject.Properties['Broken'] -and [bool]$p.Broken){
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("""$($p.Name)"" is already gone - only its entry in the installed-programs list is left ($($p.Why.Split('.')[0]).)`n`nYUMRAM now looks for that entry and anything else it left behind, and shows the list before removing anything. Registry entries are backed up first."),'YUMRAM - Clean up broken entry',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
        if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumLeftoverSearch -State $State -Program $p }
        return
    }
    # 5.24.0: a program Windows does not list has no uninstaller - YUMRAM removes it itself (forced uninstall).
    if([string]$p.Kind -eq 'Unlisted'){
        $low=([string]$p.InstallLocation).TrimEnd('\').ToLowerInvariant()
        $open=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { try{ ([string][YumRamProcActivity]::ImagePath($_.Id)).ToLowerInvariant().StartsWith($low+'\') }catch{ $false } })
        if($open.Count){ [void][System.Windows.MessageBox]::Show($script:Yum.Window,("Close ""$($p.Name)"" first - it is running ($((@($open | ForEach-Object { $_.ProcessName } | Select-Object -Unique) -join ', '))). Also check the tray."),'YUMRAM - Remove program',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Information); return }
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Remove ""$($p.Name)""?`n`nIt is not in Windows' installed-programs list, so it has no uninstaller. YUMRAM looks for its folder ($($p.InstallLocation)), shortcuts and settings and shows them before removing anything. Files go to the Recycle Bin; registry keys are backed up."),'YUMRAM - Remove program (forced)',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
        if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumLeftoverSearch -State $State -Program $p }
        return
    }
    # 5.27.4: a game managed by a launcher (Steam, Battle.net, Epic…). The launcher's uninstall is best, but when the
    # launcher says the game is not installed (or nothing happens), YUMRAM can remove it itself.
    $launcher=''; try{ $launcher=Get-YumProgramLauncher -Program $p }catch{}
    if($launcher){
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("""$($p.Name)"" is managed by $launcher.`n`nYes:  open $launcher to uninstall it (best when $launcher still knows the game).`n`nNo:  $launcher says it is not installed, or its uninstall does nothing. YUMRAM removes it itself: its folder, its entry in the installed-programs list and its leftovers. You see the list before anything is removed; files go to the Recycle Bin and registry keys are backed up.`n`nCancel:  do nothing."),'YUMRAM - Uninstall',[System.Windows.MessageBoxButton]::YesNoCancel,[System.Windows.MessageBoxImage]::Question)
        if($ans -eq [System.Windows.MessageBoxResult]::No){ Start-YumForcedRemoval -State $State -Program $p; return }
        if($ans -ne [System.Windows.MessageBoxResult]::Yes){ return }
        $State.RestoreNote=''; Start-YumUninstallRun -State $State -Program $p; return
    }
    # 5.28.4 (GitHub #21): one tick box instead of a second list to work through - its safe leftovers are removed as
    # soon as Windows confirms it is gone. Anything that may be personal is still shown for a decision.
    $q=Get-YumUninstallQuestion -Program $p; $ans=Show-YumConfirmOption @q
    if(-not $ans.Ok){ return }
    $State.AutoLeftovers=[bool]$ans.Checked
    # 5.18.0 (like Revo): as administrator, a restore point first (in the background; ~5-30 s), then the uninstaller.
    if([string]$p.Kind -ne 'Store' -and (Test-YumIsElevated)){
        Set-YumUninstallBusy -State $State -Busy $true -Text 'Asking Windows for a restore point before uninstalling…'
        $ps=[powershell]::Create()
        [void]$ps.AddScript({ param([string]$Root,$Y,[string]$Name) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; New-YumRestorePoint -Description ('YUMRAM: before uninstalling '+$Name) }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument([string]$p.Name)
        $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Program=$p}
        $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(400); $t.Tag=$job
        $t.Add_Tick({param($s,$e)
            $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
            $msg=''; try{ $msg=[string](@($j.Ps.EndInvoke($j.Handle)) | Select-Object -Last 1) }catch{}; try{$j.Ps.Dispose()}catch{}
            Set-YumUninstallBusy -State $j.State -Busy $false
            $j.State.RestoreNote=$msg
            Start-YumUninstallRun -State $j.State -Program $j.Program
        })
        $t.Start()
        return
    }
    $State.RestoreNote=''
    Start-YumUninstallRun -State $State -Program $p
}

function Start-YumUninstallRun {
    param([hashtable]$State,$Program)
    $ui=$State.Ui; $p=$Program
    $r=Start-YumProgramUninstall -Program $p
    # 5.28.4 (GitHub #16): YUMRAM runs as administrator and this uninstaller is not signed by its listed publisher -
    # say exactly what would run and let the user decide (Windows' own Apps settings stay an alternative).
    if(-not $r.Started -and $r.PSObject.Properties['NeedsConfirm'] -and $r.NeedsConfirm){
        $t=$r.Trust
        $q=("{0}`n`nFile: {1}`nListed publisher: {2}`n`nYUMRAM is running as administrator, so the uninstaller would run as administrator too. Only choose Yes if you trust this program. (No: nothing runs - you can still uninstall it from Windows Settings > Apps.)`n`nStart it?" -f [string]$r.Reason,[string]$t.File,$(if([string]$t.Publisher){[string]$t.Publisher}else{'(none)'}))
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,$q,'YUMRAM - check this uninstaller','YesNo','Warning')
        if([string]$ans -ne 'Yes'){ $ui.Details.Text=('Not started. {0}' -f [string]$r.Reason); return }
        $r=Start-YumProgramUninstall -Program $p -AllowUntrusted
    }
    if([string]$State['RestoreNote']){ $r.Reason=('{0} {1}' -f $State.RestoreNote,$r.Reason) }
    if(-not $r.Started){
        $ui.Details.Text=[string]$r.Reason
        if([string]$r.Reason -match 'missing' -and -not (Test-YumProgramStillInstalled -Program $p)){ Start-YumLeftoverSearch -State $State -Program $p }
        return
    }
    $State.Current=@{Program=$p;Run=$r;Started=(Get-Date);Exited=$null;Auto=[bool]$State['AutoLeftovers']}
    Set-YumUninstallBusy -State $State -Busy $true -Text ([string]$r.Reason)
    $ui.PanelLabel.Text='Uninstalling'
    $ui.ExplainAdvice.Text=('Follow the steps in {0}''s uninstaller. YUMRAM waits until Windows no longer lists it, then {1}. If you cancel the uninstaller, nothing else happens.' -f $p.Name,$(if([bool]$State['AutoLeftovers']){'removes its safe leftovers and shows the rest'}else{'looks for leftovers'}))
    $ui.Uninstall.Content='Stop waiting'; $ui.Uninstall.IsEnabled=$true
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(1); $t.Tag=$State
    $State.WaitTimer=$t
    $t.Add_Tick({param($s,$e)
        $st=$s.Tag; $c=$st.Current; if($null -eq $c){ $s.Stop(); return }
        $p=$c.Program; $r=$c.Run
        $running=if($null -ne $r.Job){ -not $r.Job.Handle.IsCompleted }elseif($null -ne $r.Process){ -not $r.Process.HasExited }else{$false}
        if(-not $running -and $null -eq $c.Exited){
            $c.Exited=Get-Date
            # 5.28.9: a normal-rights uninstaller's own handle (YumStart.JobRun) is let go once it ended.
            try{ if($null -ne $r.Process -and $r.Process.GetType().FullName -eq 'YumStart.JobRun'){ $r.Process.Dispose() } }catch{}
        }
        # Store apps: ask Windows only once the removal finished (that check takes ~0.5 s).
        if($null -ne $r.Job -and $running){ $st.Ui.Details.Text=('Removing {0}… ({1} s)' -f $p.Name,[int]((Get-Date)-[datetime]$c.Started).TotalSeconds); return }
        $still=Test-YumProgramStillInstalled -Program $p
        # 5.28.5: a Store app Windows would not remove - say why now (it waited 10 minutes, then said "cancelled").
        if($still -and $null -ne $r.Job -and -not $running){
            $why=Receive-YumStoreRemoveError -Job $r.Job
            if(-not $why){ $why='Windows finished but it is still listed. Press Check again in a moment; if it stays, remove it in Settings > Apps.' }
            $s.Stop(); $st.Current=$null; Set-YumUninstallBusy -State $st -Busy $false -Text ('{0} was not removed. {1}' -f $p.Name,$why)
            $st.Ui.PanelLabel.Text='What is it?'; Update-YumUninstallExplanation -State $st; return
        }
        if(-not $still){
            # 5.27.4: its uninstaller may still be deleting files in the background (a helper copy in %TEMP%);
            # looking for leftovers now finds files that are about to go and are still open. Wait up to 60 s for it.
            if($null -eq $c['Gone']){ $c.Gone=Get-Date }
            $helper=$running -or (Test-YumUninstallHelperRunning)
            if($helper -and ((Get-Date)-[datetime]$c.Gone).TotalSeconds -lt 60){
                $st.Ui.Details.Text=('{0} is uninstalled. Waiting for its uninstaller to finish deleting files… ({1} s)' -f $p.Name,[int]((Get-Date)-[datetime]$c.Gone).TotalSeconds); return
            }
            $s.Stop(); $st.Current=$null
            Write-YumLog ('Uninstall: {0} is no longer installed.' -f $p.Name)
            Add-YumUninstallHistory -Name ([string]$p.Name) -Version ([string]$p.Version) -What 'uninstalled with its own uninstaller'
            Start-YumLeftoverSearch -State $st -Program $p -Auto:([bool]$c['Auto'])
            return
        }
        # Uninstallers often hand over to a copy of themselves and exit at once; keep watching for up to 10 minutes.
        if($null -ne $c.Exited -and ((Get-Date)-[datetime]$c.Exited).TotalMinutes -ge 10){
            $s.Stop(); $st.Current=$null; Set-YumUninstallBusy -State $st -Busy $false -Text ('{0} is still installed - its uninstaller was closed or cancelled. Nothing else was changed.' -f $p.Name)
            $st.Ui.PanelLabel.Text='What is it?'; Update-YumUninstallExplanation -State $st; return
        }
        $secs=[int]((Get-Date)-[datetime]$c.Started).TotalSeconds
        $st.Ui.Details.Text=if($running){ 'Waiting for {0}''s uninstaller… ({1} s)' -f $p.Name,$secs }else{ 'The uninstaller window closed; waiting for Windows to confirm {0} is gone… ({1} s). If you cancelled it, press "Stop waiting".' -f $p.Name,$secs }
    })
    $t.Start()
}

function Stop-YumUninstallWait {
    param([hashtable]$State)
    try{ if($null -ne $State['WaitTimer']){ $State.WaitTimer.Stop() } }catch{}
    $p=$null; try{ $p=$State.Current.Program }catch{}
    try{ $r=$State.Current.Run; if($null -ne $r.Process -and $r.Process.GetType().FullName -eq 'YumStart.JobRun'){ $r.Process.Dispose() } }catch{}
    $State.Current=$null
    Set-YumUninstallBusy -State $State -Busy $false -Text $(if($p){ '{0}: stopped waiting. If it is still installed, nothing else was changed.' -f $p.Name }else{''})
    $State.Ui.PanelLabel.Text='What is it?'
    # 5.27.4 (user: "any way YUMRAM can override and delete the thing it's supposed to?"): its uninstaller (or launcher)
    # did not remove it - offer to remove it with YUMRAM instead.
    $still=$false; try{ $still=($null -ne $p -and [string]$p.Kind -ne 'Store' -and (Test-YumProgramStillInstalled -Program $p)) }catch{}
    if($still){
        $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("""$($p.Name)"" is still installed.`n`nIf its uninstaller (or $(if(($l=Get-YumProgramLauncher -Program $p)){$l}else{'launcher'})) did not work, YUMRAM can remove it itself: its folder, its entry in the installed-programs list and its leftovers. You see the list before anything is removed; files go to the Recycle Bin and registry keys are backed up.`n`nRemove it with YUMRAM?"),'YUMRAM - Remove it anyway?',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
        if($ans -eq [System.Windows.MessageBoxResult]::Yes){ Start-YumForcedRemoval -State $State -Program $p; return }
    }
    Start-YumUninstallLoad -State $State
}

function Start-YumForcedRemoval {
    # Removes a program without its uninstaller: the leftover search with its install folder and list entry ticked.
    param([hashtable]$State,$Program)
    $low=([string]$Program.InstallLocation).TrimEnd('\').ToLowerInvariant()
    if($low.Length -gt 3){
        $open=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { try{ ([string][YumRamProcActivity]::ImagePath($_.Id)).ToLowerInvariant().StartsWith($low+'\') }catch{ $false } })
        if($open.Count){ [void][System.Windows.MessageBox]::Show($script:Yum.Window,("Close ""$($Program.Name)"" first - it is running ($((@($open | ForEach-Object { $_.ProcessName } | Select-Object -Unique) -join ', ')))."),'YUMRAM - Remove program',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Information); return }
    }
    $c=$Program.PSObject.Copy(); $c | Add-Member -NotePropertyName Forced -NotePropertyValue $true -Force
    Write-YumLog ('Uninstall: removing {0} with YUMRAM (forced; its uninstaller did not remove it).' -f $Program.Name)
    Start-YumLeftoverSearch -State $State -Program $c
}

function Start-YumLeftoverSearch {
    # -Auto (GitHub #21, "Also remove the safe leftovers"): once the program is confirmed gone, the leftovers clearly its
    # own (Set-YumLeftoverAutoFlags) are removed at once, each checked again first; the rest is shown for review.
    param([hashtable]$State,$Program,[switch]$Auto)
    $ui=$State.Ui
    $forced=($Program.PSObject.Properties['Forced'] -and [bool]$Program.Forced)
    Set-YumUninstallBusy -State $State -Busy $true -Text $(if($forced){'Finding everything that belongs to {0}…' -f $Program.Name}elseif($Auto){'{0} was uninstalled. Removing what it left behind…' -f $Program.Name}else{'{0} was uninstalled. Looking for what it left behind…' -f $Program.Name})
    $ui.PanelLabel.Text='Uninstalled'; $ui.ExplainTitle.Text=[string]$Program.Name; $ui.ExplainSub.Text=$(if($forced){'removing with YUMRAM'}else{'uninstalled'})
    $ui.ExplainAdvice.Text='Looking for folders, shortcuts and registry entries it left behind…'; $ui.ExplainBody.Visibility='Collapsed'
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$P,[bool]$A) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y
        $rows=@(Find-YumProgramLeftovers -Program $P)
        $done=@(); $ran=$false
        # Never while Windows still lists it (its uninstaller was cancelled or failed after all).
        if($A -and -not (Test-YumProgramStillInstalled -Program $P)){
            $pick=@($rows | Where-Object { $_.PSObject.Properties['Auto'] -and [bool]$_.Auto })
            if($pick.Count){ $done=@(Remove-YumProgramLeftovers -Program $P -Items $pick) }
            $ran=$true
        }
        [pscustomobject]@{Rows=$rows;Done=$done;AutoRan=$ran}
    }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Program).AddArgument([bool]$Auto)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Program=$Program}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $out=$null; try{ $out=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) | Select-Object -Last 1 }catch{ try{Write-YumLogException -Context 'Leftover search failed' -Exception $_.Exception}catch{} }; try{$j.Ps.Dispose()}catch{}
        $rows=@(); $done=@(); $ran=$false
        if($null -ne $out){ $rows=@($out.Rows | Where-Object { $null -ne $_ }); $done=@($out.Done | Where-Object { $null -ne $_ }); $ran=[bool]$out.AutoRan }
        Show-YumLeftovers -State $j.State -Program $j.Program -Rows $rows -AutoDone $done -AutoRan:$ran
    })
    $t.Start()
}

function Get-YumLeftoverReport {
    # One line for what was removed: "its folder, 2 shortcuts and its list entry".
    param($Done)
    $ok=@($Done | Where-Object { $_.Removed })
    $parts=@()
    $n=@($ok | Where-Object { $_.Type -eq 'Folder' }).Count; if($n){ $parts+=$(if($n -eq 1){'1 folder'}else{"$n folders"}) }
    $n=@($ok | Where-Object { $_.Type -eq 'Shortcut' }).Count; if($n){ $parts+=$(if($n -eq 1){'1 shortcut'}else{"$n shortcuts"}) }
    $n=@($ok | Where-Object { $_.Type -in 'Task','Startup' }).Count; if($n){ $parts+=$(if($n -eq 1){'1 start-with-Windows entry or task'}else{"$n start-with-Windows entries and tasks"}) }
    $n=@($ok | Where-Object { $_.Type -eq 'Registry' }).Count; if($n){ $parts+=$(if($n -eq 1){'its entry in the installed-programs list'}else{"$n registry entries"}) }
    if($parts.Count -le 1){ return ($parts -join '') }
    return (($parts[0..($parts.Count-2)] -join ', ')+' and '+$parts[-1])
}

function Show-YumLeftovers {
    # 5.28.4 (tester: "I thought it was part of the app description"; like Revo, Geek Uninstaller and IObit): what an
    # uninstall left behind opens in its own window, grouped Safe to remove / Check first - and only when something needs
    # a decision. When the tick box already removed the safe leftovers and nothing else is left, a line says so.
    param([hashtable]$State,$Program,$Rows,$AutoDone=@(),[switch]$AutoRan)
    $ui=$State.Ui
    # After the automatic part: what is left to decide = everything not removed automatically, plus anything the
    # automatic part had to skip (locked, changed) - listed unticked, with the reason.
    $removed=@{}; $skipped=@()
    foreach($d in @($AutoDone)){ if($d.Removed){ $removed[[string]$d.Path]=$true }else{ $skipped+=$d } }
    $review=@($Rows | Where-Object { -not $removed.ContainsKey([string]$_.Path) })
    # 5.28.5: the Safe group is what is clearly the program's and holds nothing personal (Auto), not everything ticked.
    # Ticked registry settings and ProgramData folders stay ticked, but under Check first, where removing asks first.
    foreach($r in $review){ $r | Add-Member -NotePropertyName Safe -NotePropertyValue ([bool]($r.PSObject.Properties['Auto'] -and $r.Auto)) -Force }
    foreach($r in $review){ foreach($k in $skipped){ if([string]$k.Path -eq [string]$r.Path){ $r.Ticked=$false; $r.Note=('{0} - {1}' -f $r.Note,$k.Result) } } }
    Set-YumUninstallBusy -State $State -Busy $false -Text ''
    $auto=''
    if($AutoRan){
        $what=Get-YumLeftoverReport -Done $AutoDone
        $auto=if($what){ 'Removed automatically: {0} (folders and shortcuts are in the Recycle Bin, entries backed up).' -f $what }else{ 'Nothing it left behind was safe to remove without asking.' }
        if($skipped.Count){ $auto+=(' Not removed: {0}.' -f (($skipped | ForEach-Object { '{0} ({1})' -f [IO.Path]::GetFileName(([string]$_.Path).TrimEnd('\')),($_.Result -replace '^(skipped|not removed): ','') }) -join '; ')) }
    }
    $name=[string]$Program.Name
    $ui.PanelLabel.Text='Uninstalled'; $ui.ExplainTitle.Text=$name; $ui.ExplainSub.Text='uninstalled'; $ui.ExplainBody.Visibility='Collapsed'
    if(@($review).Count -eq 0){
        $ui.ExplainAdvice.Text=$(if($AutoRan){ $auto+' Nothing else is left.' }else{ 'Nothing left behind - it removed itself completely.' })
        $ui.Details.Text=$(if($AutoRan -and @($AutoDone | Where-Object Removed).Count){ '{0} was uninstalled and its leftovers removed. The list is in uninstall-last.txt in the YUMRAM folder.' -f $name }else{ '{0} was uninstalled; nothing was left behind.' -f $name })
    } else {
        $mb=Get-YumSum -Items $review -Property SizeMB
        $rest=('{0} {1} left for you to decide{2}. The ones under Safe to remove are program files, shortcuts and start entries of the program itself. The ones under Check first may hold your settings, saves or files, also when they are ticked - keep them if you are not sure.' -f @($review).Count,$(if(@($review).Count -eq 1){'thing is'}else{'things are'}),$(if($mb -gt 0){' ({0:N0} MB)' -f $mb}else{''}))
        $ui.ExplainAdvice.Text=('{0} is uninstalled. What it left behind is open in its own window.' -f $name)
        $res=$null
        try{ $res=Show-YumLeftoverWindow -Program $Program -Rows $review -Summary ((($auto,$rest) | Where-Object { $_ }) -join ' ') -ShowBackups:(@($AutoDone | Where-Object { $_.Type -in 'Registry','Task','Startup' -and $_.Removed }).Count -gt 0) }
        catch{ Write-YumLogException -Context 'Leftovers window failed' -Exception $_.Exception }
        $gone=0; $kept=@($review).Count; if($null -ne $res){ $gone=[int]$res.RemovedCount; $kept=@($res.Rows).Count }
        $after=if($gone -gt 0 -and $kept -eq 0){ 'All its leftovers were removed.' }elseif($gone -gt 0){ '{0} leftovers removed, {1} kept.' -f $gone,$kept }else{ 'Its leftovers were kept.' }
        $ui.ExplainAdvice.Text=('{0} is uninstalled. {1}' -f $name,$after)
        $ui.Details.Text=('{0} was uninstalled. {1}' -f $name,$after)
    }
    Start-YumUninstallLoad -State $State
}
function Start-YumProgramLookup {
    # 5.28.7: "Look it up" opens its own window (it was a line of text under the buttons).
    param([hashtable]$State)
    try{ [void](Show-YumProgramInfoWindow -State $State) }
    catch{ [void](Show-YumOpenProblem -What 'The "What is it?" window' -ErrorInfo $_ -Context 'Program info window failed' -RetryArgument $State -OnRetry { param($st) Start-YumProgramLookup -State $st }) }   # 5.28.9 (TODO 174)
}

function Stop-YumProgramInfoLookup {
    # GitHub #51: never waits. Closing the window (or the 90 s limit) cancels the lookup: the running winget is
    # killed, nothing further is asked, and the background job is disposed once it has ended (by a timer, not here).
    param([hashtable]$State)
    if($null -eq $State -or $null -eq $State.Ps -or $State['Stopping']){ return }
    if($State.Handle.IsCompleted){ try{ $State.Ps.Dispose() }catch{}; $State.Ps=$null; return }
    $State['Stopping']=$true
    try{ $State.Slot['Cancel']=$true; $pr=$State.Slot['Proc']; if($null -ne $pr){ $pr.Kill() } }catch{}
    try{ [void]$State.Ps.BeginStop($null,$null) }catch{}
    $ps=$State.Ps; $h=$State.Handle; $State.Ps=$null
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(2); $t.Tag=@{Ps=$ps;Handle=$h;Until=(Get-Date).AddMinutes(2)}
    $t.Add_Tick({param($s,$e) $j=$s.Tag; if($j.Handle.IsCompleted -or (Get-Date) -gt $j.Until){ $s.Stop(); if($j.Handle.IsCompleted){ try{ $j.Ps.Dispose() }catch{} } } })
    $t.Start()
}

function Show-YumProgramInfoWindow {
    # 5.28.7 (user: "look it up should show in a pop-up; I'd rather the program retrieve the information than call
    # Google, but it's a nice fallback"). Windows' package catalogue (winget) first, read in the background with a time
    # limit; the free AI answer / Wikipedia only when that has no description and online lookups are on (off unless
    # turned on, 5.28.8); Search the web (Bing, in your browser, on a click) is the last resort. -NoShow: tests (no window, no lookup).
    param([hashtable]$State,[switch]$NoShow)
    $p=$State.Ui.Items.SelectedItem; if($null -eq $p){ return $null }
    [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\ProgramInfo.xaml')
    $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $ui=@{}; foreach($n in 'Heading','Sub','BusyStrip','BusyText','What','Source','Facts','FactsText','Advice','Close','Homepage','WebSearch'){ $ui[$n]=$w.FindName($n) }
    $st=@{Window=$w;Ui=$ui;Program=$p;Ps=$null;Timer=$null;Url='';Started=(Get-Date);Slot=[hashtable]::Synchronized(@{Cancel=$false;Proc=$null})}
    foreach($c in 'Close','Homepage','WebSearch'){ $ui[$c].Tag=$st }
    $w.Tag=$st
    $w.Title=('YUMRAM - What is {0}?' -f [string]$p.Name)
    $ui.Heading.Text=[string]$p.Name; $ui.Sub.Text=[string]$p.SubTitle
    if(-not ($p.PSObject.Properties['DescText'])){ $d=''; try{ $d=Get-YumProgramDescription -Program $p }catch{}; $p | Add-Member -NotePropertyName DescText -NotePropertyValue $d -Force }
    $ui.What.Text=[string]$p.DescText
    $extra=@(); if([string]$p.SizeText -ne '—'){ $extra+=('It uses {0}.' -f $p.SizeText) }; if([string]$p.DateText -ne '—'){ $extra+=('Installed {0}.' -f $p.DateText) }
    $ui.Advice.Text=(@([string]$p.Why)+$extra | Where-Object { $_ }) -join ' '
    $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
    $ui.WebSearch.Add_Click({param($s,$e) try{ $q=$s.Tag.Program; Start-Process (Get-YumProgramSearchUrl -Name ([string]$q.Name) -Publisher ([string]$q.Publisher)) }catch{} })
    $ui.Homepage.Add_Click({param($s,$e) try{ if([string]$s.Tag.Url -match '^https://'){ Start-Process ([string]$s.Tag.Url) } }catch{} })
    if($NoShow){ return $st }
    $online=[bool]$script:Yum.Config['EnableOnlineResearch']
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,[string]$N,[string]$Pub,[bool]$On,$Slot) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Security.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; $script:YumWingetSlot=$Slot; Get-YumProgramInfo -Name $N -Publisher $Pub -Online $On }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument([string]$p.Name).AddArgument([string]$p.Publisher).AddArgument($online).AddArgument($st.Slot)
    $st.Ps=$ps; $st.Handle=$ps.BeginInvoke()
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(250); $t.Tag=$st; $st.Timer=$t
    $t.Add_Tick({param($s,$e)
        $x=$s.Tag
        if(-not $x.Handle.IsCompleted){
            $sec=((Get-Date)-$x.Started).TotalSeconds
            if($sec -gt 8){ $x.Ui.BusyText.Text='Still reading - Windows'' package catalogue can be slow the first time…' }
            if($sec -lt 90){ return }
            $s.Stop(); Stop-YumProgramInfoLookup -State $x
            Set-YumProgramInfoResult -State $x -Result $null -Note 'Windows'' package catalogue did not answer in time.'; return
        }
        $s.Stop()
        $r=$null; try{ $r=@($x.Ps.EndInvoke($x.Handle))[-1] }catch{ try{ Write-YumLogException -Context 'Program lookup failed' -Exception $_.Exception }catch{} }; try{ $x.Ps.Dispose() }catch{}
        Set-YumProgramInfoResult -State $x -Result $r
    })
    $t.Start()
    $w.Add_Closed({param($s,$e) $x=$s.Tag; try{ $x.Timer.Stop() }catch{}; Stop-YumProgramInfoLookup -State $x })
    try{ if($null -ne $script:Yum.Window){ $w.Owner=$script:Yum.Window } }catch{}
    [void]$w.ShowDialog()
    return $st
}

function Set-YumProgramInfoResult {
    # Fills the window from Get-YumProgramInfo's answer ($null: nothing came back).
    param([hashtable]$State,$Result,[string]$Note='')
    $ui=$State.Ui; $ui.BusyStrip.Visibility='Collapsed'; $nl=[Environment]::NewLine
    $cat=$null; $onl=$null; $off=$false
    if($null -ne $Result){ $cat=$Result.Catalog; $onl=$Result.Online; $off=[bool]$Result.OnlineOff }
    if($null -ne $cat -and $cat.Ok -and [string]$cat.Info.Description){
        $i=$cat.Info
        $ui.What.Text=[string]$i.Description
        $ui.Source.Text=('From Windows'' package catalogue (winget): {0}.' -f $i.Id)
        $f=@()
        $who=$(if([string]$i.Publisher){[string]$i.Publisher}else{[string]$i.Author}); if($who){ $f+=('Made by: {0}' -f $who) }
        if([string]$i.License){ $f+=('Licence: {0}' -f $i.License) }
        if([string]$i.Version){ $f+=('Newest version in the catalogue: {0}' -f $i.Version) }
        if(@($i.Tags).Count){ $f+=('Tags: {0}' -f (@($i.Tags) -join ', ')) }
        if($f.Count){ $ui.FactsText.Text=($f -join $nl); $ui.Facts.Visibility='Visible' }
        $State.Url=$(if([string]$i.Homepage){[string]$i.Homepage}else{[string]$i.PublisherUrl})
        if($State.Url -match '^https://'){ $ui.Homepage.Visibility='Visible'; $ui.Homepage.ToolTip=$State.Url }
        return
    }
    $why=$(if($Note){$Note}elseif($null -ne $cat -and [string]$cat.Why){[string]$cat.Why}else{'Windows'' package catalogue has nothing on it.'})
    if($null -ne $onl -and $onl.Ok){
        $ui.What.Text=[string]$onl.Text
        if([string]$onl.Source -eq 'AI'){ $ui.Source.Text=('{0} This answer was written automatically by Pollinations, a free online text service, and can be wrong.' -f $why) }
        else{
            $ui.Source.Text=('{0} From Wikipedia: {1}.' -f $why,[string]$onl.Title)
            if([string]$onl.Url -match '^https://'){ $State.Url=[string]$onl.Url; $ui.Homepage.Content='Wikipedia article ›'; $ui.Homepage.ToolTip=$State.Url; $ui.Homepage.Visibility='Visible' }
        }
        return
    }
    $more=$(if($off){' Looking up unknown programs online is off (Settings > Privacy and data), so nothing was sent.'}elseif($null -ne $onl -and [string]$onl.Text){' '+[string]$onl.Text}else{''})
    $ui.Source.Text=('{0}{1} Above is what YUMRAM knows itself; Search the web looks further in your browser.' -f $why,$more)
    try{ $ui.WebSearch.Style=$ui.WebSearch.TryFindResource('ScanButton') }catch{}
}

function Show-YumUninstaller {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Uninstaller.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','AllLeftovers','Reload','BusyStrip','BusyText','BusyCount','BusyBar','AdminPill','AdminText','SumCount','SumSize','SumRecent','SumBiggest','Search','SearchHint','SortBy','PanelLabel','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainPath','Uninstall','OpenLocation','Close','Details','History','LookUp','OnlineText','OnlineSource'){ $ui[$n]=$window.FindName($n) }
        $state=@{Window=$window;Ui=$ui;All=@();Shown=@();Busy=$false;Current=$null;WaitTimer=$null}
        $window.Tag=$state
        foreach($c in 'Items','AllLeftovers','Reload','Search','SortBy','Uninstall','OpenLocation','Close','LookUp','OnlineSource'){ $ui[$c].Tag=$state }
        # 5.28.6 (GitHub #37): the source link is a button now - mouse, Enter and Space all open it.
        $ui.OnlineSource.Add_Click({param($s,$e) try{ if([string]$s.ToolTip -match '^https://'){ Start-Process ([string]$s.ToolTip) } }catch{} })
        $ui.LookUp.Add_Click({param($s,$e) Start-YumProgramLookup -State $s.Tag })
        if(Test-YumIsElevated){ $ui.AdminPill.Visibility='Collapsed' }else{ $ui.AdminText.Text='Windows may ask for permission'; $ui.AdminPill.ToolTip='YUMRAM is not running as administrator, so Windows asks for permission before uninstalling programs installed for all users.' }   # 5.28.4: shorter, room for the leftovers link
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumUninstallExplanation -State $s.Tag }catch{} })
        $ui.Search.Add_TextChanged({param($s,$e) try{ $s.Tag.Ui.SearchHint.Visibility=$(if([string]$s.Text){'Collapsed'}else{'Visible'}); Update-YumUninstallList -State $s.Tag }catch{} })
        $ui.History.Add_Click({ try{ $f=Join-Path $script:Yum.ConfigDirectory 'uninstall-history.txt'; if([IO.File]::Exists($f)){ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $f) } else { [void][System.Windows.MessageBox]::Show($script:Yum.Window,'Nothing uninstalled with YUMRAM yet.','YUMRAM - Uninstall history') } }catch{} })
        $ui.AllLeftovers.Add_Click({param($s,$e) try{ Show-YumOrphanLeftovers }catch{ Write-YumLogException -Context 'Leftovers window failed' -Exception $_.Exception } })   # 5.28.4: the list of all leftovers, from here too
        $ui.SortBy.Add_SelectionChanged({param($s,$e) try{ if($null -ne $s.Tag){ Update-YumUninstallList -State $s.Tag } }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ $sel=$s.Tag.Ui.Items.SelectedItem; Start-YumUninstallLoad -State $s.Tag -KeepKey $(if($sel){'{0}|{1}' -f $sel.Name,$sel.RegistryPath}else{''}) }catch{} })
        $ui.Uninstall.Add_Click({param($s,$e) try{ if($null -ne $s.Tag.Current){ Stop-YumUninstallWait -State $s.Tag } else { Start-YumUninstallFlow -State $s.Tag } }catch{ Write-YumLogException -Context 'Uninstall failed' -Exception $_.Exception } })
        $ui.OpenLocation.Add_Click({param($s,$e) try{ $p=$s.Tag.Ui.Items.SelectedItem; if($null -ne $p -and [IO.Directory]::Exists([string]$p.InstallLocation)){ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $p.InstallLocation) } }catch{} })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        Start-YumUninstallLoad -State $state
        if(-not (Enter-YumPage -Key 'Uninstaller' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Uninstall programs' -ErrorInfo $_ -Context 'Uninstall page failed' -OnRetry { Show-YumUninstaller }) }   # 5.28.9 (TODO 174)
}
