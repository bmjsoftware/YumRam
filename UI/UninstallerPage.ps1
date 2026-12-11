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
    $mb=[double](@($all | Where-Object { $null -ne $_.SizeMB } | Measure-Object -Property SizeMB -Sum).Sum)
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

function Set-YumLeftoverView {
    # 5.28.4 (tester feedback: "I thought it was part of the app description"): what an uninstall left behind is its
    # own card and the program description is hidden meanwhile. Clicking another program shows that program, with a
    # banner to get back to the open leftovers - they never sit under another program's description.
    param([hashtable]$State,[bool]$Show)
    $ui=$State.Ui; $pending=[bool]$State['LeftPending']
    $ui.InfoPart.Visibility=$(if($Show -and $pending){'Collapsed'}else{'Visible'})
    $ui.LeftPanel.Visibility=$(if($Show -and $pending){'Visible'}else{'Collapsed'})
    $ui.LeftWaiting.Visibility=$(if(-not $Show -and $pending){'Visible'}else{'Collapsed'})
    if($pending -and $null -ne $State.LeftProgram){ $ui.LeftWaitingText.Text=('What {0} left behind is still open.' -f [string]$State.LeftProgram.Name) }
}

function Update-YumUninstallExplanation {
    param([hashtable]$State)
    $ui=$State.Ui
    if($State.Busy){ return }
    $p=$ui.Items.SelectedItem
    if($null -eq $p -and [bool]$State['LeftPending']){ Set-YumLeftoverView -State $State -Show $true; return }
    Set-YumLeftoverView -State $State -Show $false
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
    $ui.Uninstall.ToolTip=if($unlisted){'Not in Windows'' installed-programs list. YUMRAM finds its folder, shortcuts and settings and shows them before removing anything (files to the Recycle Bin, registry backed up).'}elseif($broken){'The program is already gone. Removes its entry from the list (backed up first) and anything it left behind - you see everything before it is removed.'}elseif($isSelf){'Uninstall YUMRAM from Settings > Apps (YUMRAM cannot remove itself while it runs).'}elseif([string]$p.Kind -eq 'Store'){'Removes this Store app (you can get it back from the Microsoft Store).'}else{'Runs this program''s own uninstaller, then looks for what it left behind.'}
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
        $open=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { try{ ([string]$_.Path).ToLowerInvariant().StartsWith($low+'\') }catch{ $false } })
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
    $store=([string]$p.Kind -eq 'Store')
    $msg=if($store){ 'You can get it back from the Microsoft Store.' }else{ 'Its own uninstaller opens now - follow its steps (Windows may ask for permission). YUMRAM waits until Windows no longer lists it. If you cancel the uninstaller, nothing else happens.' }
    if([string]$p.Advice -eq 'Careful'){ $msg+="`n`nCareful: $($p.Why)" }
    $ans=Show-YumConfirmOption -Title 'YUMRAM - Uninstall' -Heading $(if($store){'Remove the Store app "{0}"?' -f $p.Name}else{'Uninstall "{0}"?' -f $p.Name}) -Message $msg `
        -Option 'Also remove the safe leftovers it leaves behind' `
        -OptionNote 'Only once it is really gone: its program folder, shortcuts, start-with-Windows entries and list entry. Folders go to the Recycle Bin, entries are backed up. Its settings and anything that may be yours (saves, documents) are listed for you to decide.' `
        -OkText $(if($store){'Remove'}else{'Uninstall'}) -Warning:([string]$p.Advice -eq 'Careful')
    if(-not $ans.Ok){ return }
    $State.AutoLeftovers=[bool]$ans.Checked
    $State.LeftPending=$false; Set-YumLeftoverView -State $State -Show $false   # 5.28.4: a new uninstall closes the previous leftovers card
    # 5.18.0 (like Revo): as administrator, a restore point first (in the background; ~5-30 s), then the uninstaller.
    if([string]$p.Kind -ne 'Store' -and (Test-YumIsElevated)){
        Set-YumUninstallBusy -State $State -Busy $true -Text ('Making a Windows restore point before uninstalling {0}…' -f $p.Name)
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
        if(-not $running -and $null -eq $c.Exited){ $c.Exited=Get-Date }
        # Store apps: ask Windows only once the removal finished (that check takes ~0.5 s).
        if($null -ne $r.Job -and $running){ $st.Ui.Details.Text=('Removing {0}… ({1} s)' -f $p.Name,[int]((Get-Date)-[datetime]$c.Started).TotalSeconds); return }
        $still=Test-YumProgramStillInstalled -Program $p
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
        $open=@(Get-Process -ErrorAction SilentlyContinue | Where-Object { try{ ([string]$_.Path).ToLowerInvariant().StartsWith($low+'\') }catch{ $false } })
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
    param([hashtable]$State,$Program,$Rows,$AutoDone=@(),[switch]$AutoRan)
    $ui=$State.Ui
    Add-YumLeftoverRowText -Rows $Rows
    # After the automatic part: what is left to decide = everything not removed automatically, plus anything the
    # automatic part had to skip (locked, changed) - ticked again so one click retries it.
    $removed=@{}; $skipped=@()
    foreach($d in @($AutoDone)){ if($d.Removed){ $removed[[string]$d.Path]=$true }else{ $skipped+=$d } }
    $review=@($Rows | Where-Object { -not $removed.ContainsKey([string]$_.Path) })
    foreach($r in $review){ foreach($k in $skipped){ if([string]$k.Path -eq [string]$r.Path){ $r.Ticked=$false; $r.Line2=('{0} - {1}' -f $r.Line2,$k.Result) } } }
    $State.Leftovers=@($review)
    $State.LeftProgram=$Program
    Set-YumUninstallBusy -State $State -Busy $false -Text ''
    $State.LeftPending=$true
    $ui.LeftTitle.Text=$(if([string]$Program.Name -like 'Leftovers*'){[string]$Program.Name}else{'{0}' -f [string]$Program.Name})
    $ui.Items.SelectedItem=$null
    Set-YumLeftoverView -State $State -Show $true
    $ui.OpenBackups.Visibility=$(if(@($AutoDone | Where-Object { $_.Type -in 'Registry','Task','Startup' -and $_.Removed }).Count){'Visible'}else{'Collapsed'})
    $auto=''
    if($AutoRan){
        $what=Get-YumLeftoverReport -Done $AutoDone
        $auto=if($what){ 'Removed automatically: {0} (folders and shortcuts are in the Recycle Bin, entries backed up).' -f $what }else{ 'Nothing it left behind was safe to remove without asking.' }
        if($skipped.Count){ $auto+=(' Not removed: {0}.' -f (($skipped | ForEach-Object { '{0} ({1})' -f [IO.Path]::GetFileName(([string]$_.Path).TrimEnd('\')),($_.Result -replace '^(skipped|not removed): ','') }) -join '; ')) }
    }
    if(@($review).Count -eq 0){
        $ui.LeftText.Text=$(if($AutoRan){ $auto+' Nothing else is left.' }else{ 'Nothing left behind - it removed itself completely.' })
        # 5.18.0 (user report): no empty table with only its header when nothing was left behind.
        $ui.Leftovers.ItemsSource=$null; $ui.Leftovers.Visibility='Collapsed'; $ui.RemoveLeftovers.Visibility='Collapsed'; $ui.SkipLeftovers.Content='OK'
        $ui.ExplainAdvice.Text=('{0} is gone.' -f $Program.Name)
        $ui.Details.Text=$(if($AutoRan -and @($AutoDone | Where-Object Removed).Count){ '{0} was uninstalled and its leftovers removed. The list is in uninstall-last.txt in the YUMRAM folder.' -f $Program.Name }else{ '{0} was uninstalled; nothing was left behind.' -f $Program.Name })
    } else {
        $mb=[double](@($review | Measure-Object -Property SizeMB -Sum).Sum)
        $rest=if($AutoRan){ ('{0} more {1} your look{2}: ticked ones are safe; unticked ones may hold your settings, saves or documents - tick them only if you are sure.' -f @($review).Count,$(if(@($review).Count -eq 1){'needs'}else{'need'}),$(if($mb -gt 0){' ({0:N0} MB)' -f $mb}else{''})) }
                else{ ('{0} things it left behind{1}. Ticked ones are safe to remove; folders and shortcuts go to the Recycle Bin and registry entries are backed up first. Unticked: its settings in your account (may include your own files) - tick them if you are sure.' -f @($review).Count,$(if($mb -gt 0){' ({0:N0} MB)' -f $mb}else{''})) }
        $ui.LeftText.Text=(($auto,$rest) | Where-Object { $_ }) -join ' '
        $ui.Leftovers.Visibility='Visible'; $ui.Leftovers.ItemsSource=$null; $ui.Leftovers.ItemsSource=@($review)
        $ui.RemoveLeftovers.Visibility='Visible'; $ui.RemoveLeftovers.IsEnabled=$true; $ui.SkipLeftovers.Content='Keep them'
        $ui.ExplainAdvice.Text=('{0} is gone. Below is what it left behind.' -f $Program.Name)
        $ui.Details.Text=('{0} was uninstalled. {1} things are left for you to decide - see the panel on the right.' -f $Program.Name,@($review).Count)
    }
    Start-YumUninstallLoad -State $State
}

function Start-YumLeftoverRemoval {
    param([hashtable]$State)
    $ui=$State.Ui; $p=$State.LeftProgram
    $items=@($State.Leftovers | Where-Object { [bool]$_.Ticked })
    if($items.Count -eq 0){ $ui.Details.Text='Nothing is ticked.'; return }
    $mb=[double](@($items | Measure-Object -Property SizeMB -Sum).Sum)
    $msg=('Remove {0} leftovers{1}{2}?{3}{3}Folders and shortcuts go to the Recycle Bin. Registry entries, scheduled tasks and start-with-Windows entries are saved to a backup file first.' -f $items.Count,$(if([string]$p.Name -like 'Leftovers*'){' of removed programs'}else{' of '+$p.Name}),$(if($mb -gt 0){' ({0:N0} MB)' -f $mb}else{''}),[Environment]::NewLine)
    $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,$msg,'YUMRAM - Remove leftovers',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
    if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
    $ui.RemoveLeftovers.IsEnabled=$false
    Set-YumUninstallBusy -State $State -Busy $true -Text ('Removing {0} leftovers…' -f $items.Count)
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,$P,$I) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; @(Remove-YumProgramLeftovers -Program $P -Items $I) }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($p).AddArgument($items)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Program=$p}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $res=@(); try{ $res=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) }catch{ try{Write-YumLogException -Context 'Leftover removal failed' -Exception $_.Exception}catch{} }; try{$j.Ps.Dispose()}catch{}
        $st=$j.State; Set-YumUninstallBusy -State $st -Busy $false -Text ''
        $ok=@($res | Where-Object { $_.Removed }).Count; $bad=@($res | Where-Object { -not $_.Removed })
        $st.Ui.LeftText.Text=('Removed {0} of {1}.{2}{3}' -f $ok,$res.Count,$(if($bad.Count){' Not removed: '+(($bad | ForEach-Object { '{0} ({1})' -f [IO.Path]::GetFileName([string]$_.Path),$_.Result }) -join '; ')}else{''}),' Folders and shortcuts are in the Recycle Bin.')
        $st.Ui.Leftovers.ItemsSource=$null; $st.Ui.Leftovers.Visibility='Collapsed'; $st.Ui.RemoveLeftovers.Visibility='Collapsed'; $st.Ui.SkipLeftovers.Content='OK'
        $st.Ui.OpenBackups.Visibility=$(if(@($res | Where-Object { $_.Type -in 'Registry','Task','Startup' -and $_.Removed }).Count){'Visible'}else{'Collapsed'})
        $st.Ui.Details.Text=('{0}: {1} leftovers removed. The list of what was removed is in uninstall-last.txt in the YUMRAM folder.' -f $j.Program.Name,$ok)
    })
    $t.Start()
}

function Start-YumProgramLookup {
    # 5.18.1: a short summary of the selected program, read in the background (only its name and publisher are sent).
    # 5.27.4: a free AI answer first (Pollinations), Wikipedia if that has none; "Ask Google AI" opens Google's AI Mode.
    param([hashtable]$State)
    $ui=$State.Ui; $p=$ui.Items.SelectedItem; if($null -eq $p){return}
    if(-not [bool]$script:Yum.Config['EnableOnlineResearch']){ $ui.OnlineText.Text='Online lookups are off (Settings > Privacy and data > Online research). "Ask Google AI" still works.'; $ui.OnlineText.Visibility='Visible'; return }
    $ui.LookUp.IsEnabled=$false; $ui.OnlineText.Text='Looking it up…'; $ui.OnlineText.Visibility='Visible'; $ui.OnlineSource.Visibility='Collapsed'
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$Y,[string]$N,[string]$Pub) try{ [void][YumRamBackground]::Enter() }catch{}; foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Uninstaller.ps1'){ . (Join-Path $Root $m) }; $script:Yum=$Y; Get-YumProgramOnlineSummary -Name $N -Publisher $Pub }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument([string]$p.Name).AddArgument([string]$p.Publisher)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Program=$p}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(200); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $r=$null; try{ $r=@($j.Ps.EndInvoke($j.Handle))[0] }catch{}; try{$j.Ps.Dispose()}catch{}
        $ui=$j.State.Ui; $ui.LookUp.IsEnabled=$true
        if($ui.Items.SelectedItem -ne $j.Program){ return }   # you picked another program meanwhile
        if($null -eq $r){ $ui.OnlineText.Text='The lookup did not work - try "Ask Google AI".'; return }
        $ui.OnlineText.Text=[string]$r.Text
        $src=''; try{ $src=[string]$r.Source }catch{}
        if($r.Ok -and $src -eq 'AI'){ $ui.OnlineSource.Text='Free AI answer - can be wrong. Double-check ›'; $ui.OnlineSource.ToolTip=(Get-YumProgramSearchUrl -Name ([string]$j.Program.Name) -Publisher ([string]$j.Program.Publisher)); $ui.OnlineSource.Visibility='Visible' }
        elseif($r.Ok -and [string]$r.Url){ $ui.OnlineSource.Text=('Source: Wikipedia - {0} ›' -f $r.Title); $ui.OnlineSource.ToolTip=[string]$r.Url; $ui.OnlineSource.Visibility='Visible' }
    })
    $t.Start()
}

function Show-YumUninstaller {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Uninstaller.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','Reload','BusyStrip','BusyText','BusyCount','BusyBar','AdminPill','AdminText','SumCount','SumSize','SumRecent','SumBiggest','Search','SearchHint','SortBy','PanelLabel','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainPath','Uninstall','OpenLocation','LeftPanel','InfoPart','LeftWaiting','LeftWaitingText','BackToLeftovers','LeftTitle','LeftText','Leftovers','RemoveLeftovers','SkipLeftovers','OpenBackups','Close','Details','History','LookUp','WebSearch','OnlineText','OnlineSource'){ $ui[$n]=$window.FindName($n) }
        $state=@{Window=$window;Ui=$ui;All=@();Shown=@();Busy=$false;Current=$null;WaitTimer=$null;Leftovers=@();LeftProgram=$null}
        $window.Tag=$state
        foreach($c in 'Items','Reload','Search','SortBy','Uninstall','OpenLocation','Leftovers','RemoveLeftovers','SkipLeftovers','BackToLeftovers','OpenBackups','Close','LookUp','WebSearch','OnlineSource'){ $ui[$c].Tag=$state }
        $ui.WebSearch.Add_Click({param($s,$e) try{ $p=$s.Tag.Ui.Items.SelectedItem; if($p){ Start-Process (Get-YumProgramSearchUrl -Name ([string]$p.Name) -Publisher ([string]$p.Publisher)) } }catch{} })
        $ui.OnlineSource.Add_MouseLeftButtonUp({param($s,$e) try{ if([string]$s.ToolTip -match '^https://'){ Start-Process ([string]$s.ToolTip) } }catch{} })
        $ui.LookUp.Add_Click({param($s,$e) try{ Start-YumProgramLookup -State $s.Tag }catch{} })
        if(Test-YumIsElevated){ $ui.AdminPill.Visibility='Collapsed' }else{ $ui.AdminText.Text='Not administrator: Windows asks before uninstalling "all users" programs' }
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumUninstallExplanation -State $s.Tag }catch{} })
        $ui.Search.Add_TextChanged({param($s,$e) try{ $s.Tag.Ui.SearchHint.Visibility=$(if([string]$s.Text){'Collapsed'}else{'Visible'}); Update-YumUninstallList -State $s.Tag }catch{} })
        $ui.History.Add_Click({ try{ $f=Join-Path $script:Yum.ConfigDirectory 'uninstall-history.txt'; if([IO.File]::Exists($f)){ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $f) } else { [void][System.Windows.MessageBox]::Show($script:Yum.Window,'Nothing uninstalled with YUMRAM yet.','YUMRAM - Uninstall history') } }catch{} })
        $ui.SortBy.Add_SelectionChanged({param($s,$e) try{ if($null -ne $s.Tag){ Update-YumUninstallList -State $s.Tag } }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ $sel=$s.Tag.Ui.Items.SelectedItem; Start-YumUninstallLoad -State $s.Tag -KeepKey $(if($sel){'{0}|{1}' -f $sel.Name,$sel.RegistryPath}else{''}) }catch{} })
        $ui.Uninstall.Add_Click({param($s,$e) try{ if($null -ne $s.Tag.Current){ Stop-YumUninstallWait -State $s.Tag } else { Start-YumUninstallFlow -State $s.Tag } }catch{ Write-YumLogException -Context 'Uninstall failed' -Exception $_.Exception } })
        $ui.OpenLocation.Add_Click({param($s,$e) try{ $p=$s.Tag.Ui.Items.SelectedItem; if($null -ne $p -and [IO.Directory]::Exists([string]$p.InstallLocation)){ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $p.InstallLocation) } }catch{} })
        # Leftover tick boxes: the row remembers the tick (the list reuses row visuals while scrolling).
        $ui.Leftovers.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $cb=$e.OriginalSource; if($cb -is [System.Windows.Controls.CheckBox]){ foreach($r in @($s.Tag.Leftovers)){ if([string]$r.Path -eq [string]$cb.Tag){ $r.Ticked=[bool]$cb.IsChecked } } } }catch{} })
        $ui.RemoveLeftovers.Add_Click({param($s,$e) try{ Start-YumLeftoverRemoval -State $s.Tag }catch{ Write-YumLogException -Context 'Leftover removal failed' -Exception $_.Exception } })
        $ui.SkipLeftovers.Add_Click({param($s,$e) $st=$s.Tag; $st.LeftPending=$false; $st.Ui.LeftPanel.Visibility='Collapsed'; $st.Leftovers=@(); $st.Ui.PanelLabel.Text='What is it?'; Update-YumUninstallExplanation -State $st })
        $ui.BackToLeftovers.Add_Click({param($s,$e) try{ $st=$s.Tag; $st.Ui.Items.SelectedItem=$null; Update-YumUninstallExplanation -State $st }catch{} })   # 5.28.4
        $ui.OpenBackups.Add_Click({param($s,$e) try{ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f (Get-YumUninstallBackupDirectory)) }catch{} })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        Start-YumUninstallLoad -State $state
        if(-not (Enter-YumPage -Key 'Uninstaller' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { Write-YumLogException -Context 'Uninstall page failed' -Exception $_.Exception; Show-YumMessage -Message ("Uninstall programs could not be opened.`n`n{0}" -f $_.Exception.Message) -Title 'YUMRAM - Uninstall programs' -Buttons 'OK' -Icon 'Error' }
}
