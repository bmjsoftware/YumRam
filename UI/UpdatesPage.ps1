#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.19.0: Updates page (Core\DeviceUpdates.ps1 + Get-YumOutdatedApps in Core\Security.ps1 do the work).
# Programs (winget), drivers and firmware (Windows Update's hardware catalogue), BIOS age, graphics drivers and
# waiting Windows updates - read in background runspaces; nothing is installed until a button is pressed.

function Start-YumUpdatesJob {
    param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done)
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param([string]$Root,$Y,[string]$WorkText,$Arg) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\DeviceUpdates.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Y
        & ([scriptblock]::Create($WorkText)) $Arg
    }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum).AddArgument($Work.ToString()).AddArgument($Argument)
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Done=$Done}
    $State.Jobs=[int]$State['Jobs']+1
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(300); $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag; if(-not $j.Handle.IsCompleted){return}; $s.Stop()
        $j.State.Jobs=[math]::Max(0,[int]$j.State['Jobs']-1)
        $res=@(); try{ $res=@($j.Ps.EndInvoke($j.Handle)) }catch{ try{Write-YumLogException -Context 'Updates background work failed' -Exception $_.Exception}catch{} }
        try{$j.Ps.Dispose()}catch{}
        try{ & $j.Done $j.State $res }catch{ try{Write-YumLogException -Context 'Updates page update failed' -Exception $_.Exception}catch{} }
    })
    $t.Start()
}

function Update-YumAutoUpdateNote {
    # 5.29.3 (Q-037): programs the automatic run left alone are named, with the reason. They used to wait without a word.
    param([hashtable]$State)
    $t=''
    if([bool]$script:Yum.Config['AppAutoUpdate']){ $t=Get-YumAutoUpdateNote -Run (Read-YumAppUpdateJson 'app-update-auto.json' $null) -Offered @($State.Apps | Where-Object { $null -ne $_ -and $_.Action -eq 'update' } | ForEach-Object { [string]$_.Name }) }
    $State.Ui.AutoNote.Text=$t; $State.Ui.AutoNote.Visibility=$(if($t){'Visible'}else{'Collapsed'})
}

function Get-YumUpdatesSummary {
    # 5.29.3 (Q-034): the numbers above the list and the line under it. "Up to date" and "0" only after a check that worked;
    # otherwise "Not checked". A number with + = there may be more. AppsUnread / DevicesUnread: why a check has no full answer.
    param([hashtable]$State)
    $apps=@($State.Apps | Where-Object { $null -ne $_ -and $_.Action -eq 'update' }); $dev=@($State.Devices | Where-Object { $null -ne $_ })
    $noApps=[string]$State['AppsUnread']; $noDev=[string]$State['DevicesUnread']
    $say={ param([int]$n,[string]$Unread) if(-not $Unread){ [string]$n }elseif($n){ ('{0}+' -f $n) }else{ 'Not checked' } }
    $drv=@($dev | Where-Object { $_.Area -eq 'Driver' -and $_.Action -eq 'wu' }).Count
    $fw=@($dev | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -eq 'wu' }).Count
    $bios=$dev | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -ne 'wu' } | Select-Object -First 1
    $win=$dev | Where-Object { $_.Area -eq 'Windows' -and $null -ne $_.Data } | Select-Object -First 1
    $o=[ordered]@{Apps='checking…';Drivers='checking…';Firmware='checking…';Windows='checking…';AppsLine='looking for program updates…';DevicesLine='asking Windows Update for drivers and firmware…'}
    if($null -ne $State['AppsDone']){
        $o.Apps=$(if(-not $State.AppsAvailable){'—'}else{ & $say @($apps | Where-Object { $_.StateText -ne 'Updated ' }).Count $noApps })
        $o.AppsLine=$(if(-not $State.AppsAvailable){'program updates: winget is not installed'}elseif($noApps -and -not $apps.Count){'program updates could not be checked'}elseif($noApps){'at least {0} programs can be updated' -f $apps.Count}else{'{0} programs can be updated' -f $apps.Count})
    }
    if($null -ne $State['DevicesDone']){
        $o.Drivers=(& $say $drv $noDev)
        $o.Firmware=$(if($fw){'{0} update{1}' -f $fw,$(if($fw -eq 1){''}else{'s'})}elseif($bios){[string]$bios.Data.BiosVersion}elseif($noDev){'Not checked'}else{'—'})
        $o.Windows=$(if($win){'{0} waiting' -f @($win.Data).Count}elseif($noDev){'Not checked'}else{'Up to date'})
        $o.DevicesLine=$(if($noDev){'drivers and Windows: '+$noDev}else{'{0} driver and {1} firmware updates' -f $drv,$fw})
    }
    return [pscustomobject]$o
}

function New-YumNotCheckedRow {
    # The line in the list for a check that gave no answer, or only part of one (5.29.3, Q-034).
    param([ValidateSet('Program','Driver')][string]$Area,[string]$Why,[bool]$Partly=$false)
    $name=$(if($Area -eq 'Program'){ if($Partly){'There may be more program updates'}else{'Program updates could not be checked'} }else{ if($Partly){'There may be more driver and Windows updates'}else{'Driver and Windows updates could not be checked'} })
    $adv=$(if($Area -eq 'Program'){'Press Check again. If it stays like this, use each program''s own "check for updates" for now.'}else{'Press Check again. If it stays like this, open Windows Settings > Windows Update and look there.'})
    return (New-YumUpdateRow -Area $Area -Name $name -State 'Info' -StateText 'Not checked' -Text $Why -Advice $adv)
}

function Get-YumProgramsAfterRun {
    # What still waits after an update run. When the second look failed or was only partly read, the programs from before that
    # are neither confirmed as updated nor in the new list stay in the list (5.29.3, Q-034). -Confirmed: row keys.
    param([object[]]$Before,[object[]]$Fresh,[bool]$FreshOk,[string[]]$Confirmed=@())
    $out=@($Fresh | Where-Object { $null -ne $_ }); if($FreshOk){ return $out }
    $have=@($out | ForEach-Object { Get-YumUpdateRowKey $_ })+@($Confirmed)
    return @($out+@($Before | Where-Object { $null -ne $_ -and $have -notcontains (Get-YumUpdateRowKey $_) }))
}

function Get-YumUnconfirmedRows {
    # Programs from the run that did not end as updated and have no line in the list: never leave them out without a word.
    param([object[]]$RunRows,[hashtable]$Final,[object[]]$Shown)
    $have=@($Shown | Where-Object { $null -ne $_ -and $null -ne $_.Data } | ForEach-Object { Get-YumUpdateRowKey $_.Data })
    foreach($r in @($RunRows | Where-Object { $null -ne $_ })){
        $k=Get-YumUpdateRowKey $r.Data; $f=$Final[$k]
        if($null -eq $f -or [bool]$f.Ok -or $have -contains $k){ continue }
        New-YumUpdateRow -Area 'Program' -Name $r.Data.Name -State 'Warning' -StateText 'Not confirmed' -Text ('{0} -> {1}' -f $r.Data.Version,$r.Data.Available) -Advice ([string]$f.Text) -Data $r.Data
    }
}

function Update-YumUpdatesList {
    param([hashtable]$State)
    $ui=$State.Ui
    # 5.28.4 (#19): History shows past program updates; a program list adds "Install" rows below the updates.
    if([bool]$State['ShowHistory']){ $rows=@(New-YumAppHistoryRows) }
    else{ $rows=@(@($State.Apps)+@($State.Devices)+@($State['Imported']) | Where-Object { $null -ne $_ }) }
    try{ $ui.History.Content=$(if([bool]$State['ShowHistory']){'Back to updates'}else{'History'}) }catch{}
    try{ $hv=[bool]$State['ShowHistory']; $ui.ListTitle.Text=$(if($hv){'Update history'}else{'Updates waiting'}); foreach($c in 'UpdateAll','UpdatePicked','PickAll'){ $ui[$c].Visibility=$(if($hv){'Collapsed'}else{'Visible'}) } }catch{}
    try{ Update-YumAutoUpdateNote -State $State }catch{}
    $rank=@{Bad=0;Warning=1;Info=2;Good=3}
    # Waiting updates first - firmware, then drivers, then Windows, then programs - then the information lines.
    $kind=@{Firmware=0;Driver=1;Windows=2;Program=3;Install=4;History=5}
    # A row that is updating / just updated keeps its place (its colour changes, not its position).
    if(-not [bool]$State['ShowHistory']){ $rows=@($rows | Sort-Object @{Expression={ if([string]$_.Action -in 'update','wu'){ 1 }else{ $rank[[string]$_.State] } }},@{Expression={ $kind[[string]$_.Area] }},@{Expression={ [array]::IndexOf($rows,$_) }}) }
    $sel=$ui.Items.SelectedItem
    foreach($r in $rows){ try{ if([bool]$r.Pickable){ $r.Selected=[bool]$State.Picked.ContainsKey([string]$r.Key) } }catch{} }
    $ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=$rows
    $pick=@($rows | Where-Object { [bool]$_.Pickable }); $chosen=@($pick | Where-Object { [bool]$_.Selected })
    $ui.UpdatePicked.Content=$(if($chosen.Count){'Update selected ({0})' -f $chosen.Count}else{'Update selected'}); $ui.UpdatePicked.IsEnabled=($chosen.Count -gt 0 -and -not [bool]$State['Busy'])
    $ui.PickAll.IsChecked=($pick.Count -gt 0 -and $chosen.Count -eq $pick.Count); $ui.PickAll.IsEnabled=($pick.Count -gt 0 -and -not [bool]$State['Busy'])
    if($null -ne $sel){ foreach($r in $rows){ if([string]$r.Name -eq [string]$sel.Name -and [string]$r.Area -eq [string]$sel.Area){ $ui.Items.SelectedItem=$r; break } } }
    $say=Get-YumUpdatesSummary -State $State
    $ui.SumApps.Text=$say.Apps; $ui.SumDrivers.Text=$say.Drivers; $ui.SumFirmware.Text=$say.Firmware; $ui.SumWindows.Text=$say.Windows
    $ui.UpdateAll.IsEnabled=(-not [bool]$State['Busy']) -and (@($State.Apps | Where-Object { $_.Action -eq 'update' }).Count -gt 0)
    if(-not [bool]$State['Busy'] -and -not [string]$State['Message']){
        $ui.Details.Text=('{0}  •  {1}  •  {2:T}' -f $say.AppsLine,$say.DevicesLine,(Get-Date))
    }
}

function Start-YumUpdatesLoad {
    param([hashtable]$State)
    $State.Apps=@(); $State.Devices=@(); $State.AppsDone=$null; $State.DevicesDone=$null; $State.AppsAvailable=$true; $State.AppsUnread=''; $State.DevicesUnread=''; $State.Message=''
    Update-YumUpdatesList -State $State
    Start-YumUpdatesJob -State $State -Work { param($a) Get-YumOutdatedApps } -Done {
        param($st,$res)
        $r=$res | Select-Object -First 1; if($null -eq $r){ $r=[pscustomobject]@{Available=$true;Readable=$false;Complete=$false;Apps=@();Pinned=@();Note='The program check stopped.'} }; $st.AppsDone=$true; $st.AppsAvailable=[bool]$r.Available
        $st.RawApps=@($r.Apps); $st.RawPinned=@($(if($r.PSObject.Properties['Pinned']){$r.Pinned}else{@()})); $st.LastChecked=Get-Date; $st.Publishers=@{}; $readable=[bool]$r.Readable
        $st.AppsUnread=$(if($st.AppsAvailable -and -not ($readable -and [bool]$r.Complete)){ if([string]$r.Note){[string]$r.Note}else{'WinGet gave no answer YUMRAM could read.'} }else{''})
        if(-not $st.AppsAvailable){ $st.RawApps=$null; $st.Apps=@(New-YumUpdateRow -Area 'Program' -Name 'Program updates need winget' -State 'Info' -Text 'winget (App Installer) is not on this PC.' -Advice 'winget is free and open source. Install "App Installer" from the Microsoft Store to let YUMRAM update programs.' -Action 'open:https://apps.microsoft.com/detail/9NBLGGH4NNS1' -ActionText 'Get App Installer ›') }
        elseif(-not $readable){ $st.RawApps=$null; $st.Apps=@(New-YumUpdateRow -Area 'Program' -Name 'Program updates could not be read' -State 'Info' -StateText 'Not checked' -Text ([string]$r.Note) -Advice 'YUMRAM only updates a program when it can read exactly which package it is. Press Check again later, or run "winget upgrade" in a terminal.') }
        else{ Update-YumProgramRowsFromState -State $st; Start-YumPublisherCheck -State $st }
        Update-YumUpdatesList -State $st
    }
    Start-YumUpdatesJob -State $State -Work { param($a) [pscustomobject]@{Offers=(Get-YumWindowsUpdateOffers);Firmware=(Get-YumFirmwareInfo);Gpus=@(Get-YumGraphicsDrivers)} } -Done {
        param($st,$res)
        $r=$res | Select-Object -First 1; $st.DevicesDone=$true; if($null -eq $r){ $st.DevicesUnread='The check stopped.'; $st.Devices=@(New-YumNotCheckedRow -Area Driver -Why $st.DevicesUnread); Update-YumUpdatesList -State $st; return }
        $full=([bool]$r.Offers.Available -and (-not $r.Offers.PSObject.Properties['Complete'] -or [bool]$r.Offers.Complete))
        $st.DevicesUnread=$(if($full){''}elseif([string]$r.Offers.Note){[string]$r.Offers.Note}else{'Windows Update gave no answer.'})
        $st.Devices=@(ConvertTo-YumDeviceUpdateRows -Offers $r.Offers -Firmware $r.Firmware -Gpus $r.Gpus)
        if(-not $full){ $st.Devices=@(@(New-YumNotCheckedRow -Area Driver -Why $st.DevicesUnread -Partly ([bool]$r.Offers.Available))+$st.Devices) }
        if($full -and -not @($st.Devices | Where-Object { $_.Action -eq 'wu' }).Count){ $st.Devices=@(@(New-YumUpdateRow -Area 'Driver' -Name 'No driver or firmware updates waiting' -State 'Good' -Text 'Windows Update''s hardware catalogue has nothing newer for this PC.' -Advice 'The graphics driver and BIOS lines below show what you have.' -StateText 'Up to date')+$st.Devices) }
        Update-YumUpdatesList -State $st
    }
}

function Update-YumUpdatesExplanation {
    param([hashtable]$State)
    $ui=$State.Ui; $r=$ui.Items.SelectedItem
    if($null -eq $r){ return }
    $ui.ExplainTitle.Text=[string]$r.Name
    $extra=''
    try{ if($r.Action -eq 'wu' -and [string]$r.Data.Description){ $extra="`n`n"+[string]$r.Data.Description } }catch{}
    $ui.ExplainText.Text=[string]$r.Text+$extra
    $ui.ExplainAdviceLabel.Visibility=$(if([string]$r.Advice){'Visible'}else{'Collapsed'})
    $ui.ExplainAdvice.Text=[string]$r.Advice
    $ui.Act.Visibility=$(if([string]$r.Action){'Visible'}else{'Collapsed'})
    $ui.Act.Content=[string]$r.ActionText
    $ui.Act.IsEnabled=-not [bool]$State['Busy']
    $ui.Act.Tag=$State
    # 5.28.4 (#19): "Skip this version" / "Never update this" for a program waiting for an update.
    try{
        $canHold=($r.Area -eq 'Program' -and [string]$r.Action -in 'update','trust' -and $null -ne $r.Data -and -not [bool]$State['Busy'])
        $ui.HoldPanel.Visibility=$(if($canHold){'Visible'}else{'Collapsed'})
        $ui.HoldVersion.Content=$(if($canHold){'Skip {0}' -f $r.Data.Available}else{'Skip this version'})
    }catch{}
    Update-YumUpdateBusyUi -State $State
}

function Update-YumUpdateBusyUi {
    # 5.19.1 (user: the "Update to ..." button should turn into a loading bar showing the update): while something
    # installs, the action button is replaced by a bar with what is being installed, "n of N" and the time so far.
    param([hashtable]$State)
    $ui=$State.Ui
    if(-not [bool]$State['Busy']){ if($ui.ActBusy.Visibility -ne 'Collapsed'){ $ui.ActBusy.Visibility='Collapsed' }; return }
    $ui.Act.Visibility='Collapsed'; $ui.ActBusy.Visibility='Visible'
    try{ if($ui['ActStop']){ $pp=$State['Progress']; $ui.ActStop.Visibility=$(if($null -ne $pp){'Visible'}else{'Collapsed'}); if($null -ne $pp -and -not [bool]$pp['Stop'] -and -not $ui.ActStop.IsEnabled){ $ui.ActStop.IsEnabled=$true; $ui.ActStop.Content='Stop' } } }catch{}
    $ui.ActBusyText.Text=[string]$State['BusyText']
    $secs=0; try{ $secs=[int]((Get-Date)-[datetime]$State['BusyStarted']).TotalSeconds }catch{}
    $time=if($secs -ge 60){'{0}:{1:00}' -f [int][math]::Floor($secs/60),($secs%60)}else{'{0} s' -f $secs}
    $p=$State['Progress']
    if($null -ne $p -and [int]$p.Total -gt 1){
        $ui.ActBusyBar.IsIndeterminate=$false; $ui.ActBusyBar.Value=[math]::Min(99,100.0*([int]$p.Done+0.5)/[int]$p.Total)
        $ui.ActBusyCount.Text=('{0} of {1}  •  {2}' -f [math]::Min([int]$p.Total,[int]$p.Done+1),[int]$p.Total,$time)
    } else {
        if(-not $ui.ActBusyBar.IsIndeterminate){ $ui.ActBusyBar.IsIndeterminate=$true }
        $ui.ActBusyCount.Text=$time
    }
}

function Set-YumUpdateRowState {
    # Shows in the list which program is updating now, and which are done or failed.
    param($Row,[string]$State,[string]$Text)
    if($null -eq $Row){ return }
    try{ $Row.State=$State; $Row.StateText=$Text }catch{}
}

function New-YumProgramRows {
    # Rows for programs winget can update (from Get-YumOutdatedApps). 5.28.4 (GitHub #19): every row names the exact
    # package ID and its source; held programs stay in the list, marked; WinGet's own pins and IDs WinGet shortened are
    # shown but never updated by YUMRAM; a publisher that changed since YUMRAM first saw the package stops the update.
    param([object[]]$Apps,[object[]]$Pinned=@(),[hashtable]$Info=@{})
    $holds=@(); try{ $holds=@(Get-YumAppHolds) }catch{}
    $rows=@()
    foreach($a in @($Apps | Where-Object { $null -ne $_ })){
        $src=$(if($a.PSObject.Properties['Source'] -and [string]$a.Source){[string]$a.Source}else{''})
        $prov=$(if($src){'{0} from {1}' -f $a.Id,$src}else{[string]$a.Id})
        $srcText=switch($src){ 'winget'{'the WinGet community catalogue (checked by Microsoft''s pipeline, installers from the maker)'} 'msstore'{'the Microsoft Store'} ''{'WinGet'} default{('the "{0}" source set up on this PC' -f $src)} }
        $adv=('YUMRAM updates exactly package {0} from {1}, to version {2} - the version you see here. Just before it starts, YUMRAM checks that the same source still offers that version; if anything changed it stops and asks you to look again. The program may close while it updates.' -f $a.Id,$srcText,$a.Available)
        $text=('{0} -> {1}  {2}  {3}' -f $a.Version,$a.Available,[char]0x2022,$prov)
        $i=$null; if($Info.ContainsKey([string]$a.Id)){ $i=$Info[[string]$a.Id] }
        if($null -ne $i){ $text+=$(if([string]$i.Publisher){'  {0}  {1}' -f [char]0x2022,$i.Publisher}else{'  {0}  publisher unknown' -f [char]0x2022}) }
        if([bool]$a.Truncated){
            $rows+=New-YumUpdateRow -Area 'Program' -Name $a.Name -State 'Info' -StateText 'Check in WinGet' -Text $text -Advice 'WinGet shortened this program''s name or ID on this PC (it does that for very long names), so YUMRAM cannot be sure which package it is and leaves it alone. Update it with the program''s own updater, or run "winget upgrade" in a terminal.' -Data $a
            continue
        }
        $h=Get-YumAppHold -App $a -Holds $holds
        if($null -ne $h){
            $always=([string]$h.Mode -eq 'Always')
            $rows+=New-YumUpdateRow -Area 'Program' -Name $a.Name -State 'Info' -StateText $(if($always){'Never updated'}else{'Skipped'}) -Text $text -Advice $(if($always){'You chose to leave this program as it is. Update all, Update selected, automatic updates and the Health check leave it alone until you press the button.'}else{('You skipped version {0}. YUMRAM offers the update again when a newer version comes out, or now if you press the button.' -f $a.Available)}) -Action 'resume' -ActionText 'Update it again' -Data $a
            continue
        }
        $row=New-YumUpdateRow -Area 'Program' -Name $a.Name -State 'Warning' -Text $text -Advice $adv -Action 'update' -ActionText ('Update to {0}' -f $a.Available) -Data $a
        if($null -ne $i -and [string]$i.State -eq 'Changed'){
            $row.State='Bad'; $row.StateText='Publisher changed'; $row.Action='trust'; $row.ActionText='I checked it - update'; $row.Pickable=$false
            $row.Advice=('The publisher of {0} in WinGet is now "{1}"; when YUMRAM first saw it, it was "{2}". That can be a normal rename or a different maker. YUMRAM does not update it until you have checked (the program''s website, the publisher''s name) and pressed the button.' -f $a.Id,$i.Publisher,$i.Previous)
        }
        $rows+=$row
    }
    foreach($p in @($Pinned | Where-Object { $null -ne $_ })){
        $rows+=New-YumUpdateRow -Area 'Program' -Name $p.Name -State 'Info' -StateText 'Pinned in WinGet' -Text ('{0} -> {1}  {2}  {3}' -f $p.Version,$p.Available,[char]0x2022,$p.Id) -Advice ('This program is pinned in WinGet on this PC, so WinGet holds it back and YUMRAM leaves it alone too. To allow updates again: winget pin remove --id {0}' -f $p.Id) -Data $p
    }
    return @($rows)
}

function New-YumAppHistoryRows {
    # 5.28.4 (#19): the History view - every program update YUMRAM tried, newest first.
    $rows=@()
    foreach($h in @(Get-YumAppUpdateHistory | Select-Object -First 150)){
        $o=[string]$h.Outcome
        $st=switch($o){ 'Updated'{'Good'} 'Installed'{'Good'} 'NotChanged'{'Warning'} 'NotVerified'{'Warning'} default{'Bad'} }
        $word=switch($o){ 'Updated'{'Updated'} 'Installed'{'Installed'} 'NotChanged'{'Not changed'} 'NotVerified'{'Not confirmed'} 'Removed'{'Removed'} 'Review'{'Stopped to check'} default{'Not updated'} }
        $when=''; try{ $when=([datetime]::Parse([string]$h.Time,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)).ToLocalTime().ToString('d MMM yyyy HH:mm',[Globalization.CultureInfo]::InvariantCulture) }catch{}
        $ver=$(if([string]$h.Now){'{0} -> {1}' -f $h.From,$h.Now}elseif([string]$h.From){'{0} -> {1} (asked)' -f $h.From,$h.To}else{[string]$h.To})
        $how=switch([string]$h.How){ 'Automatic'{'automatic'} 'Command line'{'command line'} default{'by you'} }
        $text=('{0}  {1}  {2}  {1}  {3}{4}  {1}  {5}' -f $when,[char]0x2022,$ver,$h.Id,$(if([string]$h.Source){' ('+$h.Source+')'}else{''}),$how)
        $adv=@(); if([string]$h.Note){ $adv+=[string]$h.Note }; if([string]$h.Publisher){ $adv+=('Publisher: {0}.' -f $h.Publisher) }; if([string]$h.Code){ $adv+=('WinGet result {0}{1}.' -f $h.Code,$(if([int]$h.InstallerCode){', installer {0}' -f $h.InstallerCode}else{''})) }; if([bool]$h.Reboot){ $adv+='A restart finishes it.' }
        $rows+=New-YumUpdateRow -Area 'History' -Name $(if([string]$h.Name){[string]$h.Name}else{[string]$h.Id}) -State $st -StateText $word -Text $text -Advice ($adv -join ' ')
    }
    if(-not $rows.Count){ $rows+=New-YumUpdateRow -Area 'History' -Name 'No program updates yet' -State 'Info' -StateText 'History' -Text 'Updates YUMRAM runs for you are listed here, with the version WinGet confirmed afterwards.' -Advice '' }
    return $rows
}

function Update-YumProgramRowsFromState {
    # Rebuilds the program rows from the last WinGet answer (after a hold, a resume or the publisher check).
    param([hashtable]$State)
    if($null -eq $State['RawApps']){ return }
    $info=@{}; try{ if($State['Publishers']){ $info=$State.Publishers } }catch{}
    $rows=@(New-YumProgramRows -Apps @($State.RawApps) -Pinned @($State['RawPinned']) -Info $info)
    if([string]$State['AppsUnread']){ $rows+=New-YumNotCheckedRow -Area Program -Why ([string]$State.AppsUnread) -Partly ($rows.Count -gt 0) }
    if(-not $rows.Count){ $rows=@(New-YumUpdateRow -Area 'Program' -Name 'Every program is up to date' -State 'Good' -Text 'winget found no newer versions.' -Advice 'Programs winget does not know (some games and tools) update themselves.' -StateText 'Up to date') }
    foreach($k in @($State.Picked.Keys)){ if(-not @($rows | Where-Object { [string]$_.Key -eq $k -and [bool]$_.Pickable }).Count -and $k -like 'Program|*'){ [void]$State.Picked.Remove($k) } }
    $State.Apps=$rows
}

function Start-YumPublisherCheck {
    # Background: publisher and official page for each update (exact ID + source). The first time a package is seen its
    # publisher is remembered; later a different publisher stops that update until you have looked.
    param([hashtable]$State)
    $list=@(@($State.RawApps) | Where-Object { $null -ne $_ -and -not [bool]$_.Truncated } | ForEach-Object { [pscustomobject]@{Id=[string]$_.Id;Source=[string]$_.Source} })
    if(-not $list.Count){ return }
    Start-YumUpdatesJob -State $State -Argument $list -Work {
        param($a)
        $w=Get-YumWingetPath; $out=@{}
        foreach($p in @($a)){
            $i=Get-YumWingetPackageInfo -Winget $w -Id $p.Id -Source $p.Source
            $st=Get-YumAppPublisherState -Id $p.Id -Source $p.Source -Info $i
            $prev=''; try{ $k=Get-YumAppKnown; $key=('{0}|{1}' -f $p.Source,$p.Id); if($k.PSObject.Properties[$key]){ $prev=[string]$k.$key.Publisher } }catch{}
            if($st -eq 'New'){ try{ [void](Update-YumAppKnown -Id $p.Id -Source $p.Source -Publisher ([string]$i.Publisher) -Homepage ([string]$i.Homepage)) }catch{} }
            $out[$p.Id]=[pscustomobject]@{Publisher=[string]$i.Publisher;Homepage=[string]$i.Homepage;InstallerType=[string]$i.InstallerType;State=$st;Previous=$prev}
        }
        $out
    } -Done {
        param($st,$res)
        $m=$res | Select-Object -First 1; if($m -isnot [hashtable] -or [bool]$st['Busy']){ return }
        $st.Publishers=$m; Update-YumProgramRowsFromState -State $st; Update-YumUpdatesList -State $st
    }
}

function Start-YumProgramUpdates {
    # 5.24.0: one or more winget updates, one after another, in the background. Then (1) the ones that failed for lack
    # of administrator rights are retried together behind ONE Windows permission prompt, and (2) the installed versions
    # are read again - a row only says "Updated " once winget confirms the new version (user: "wait for response
    # before confirming updates completion"). Failures say why, in plain words.
    param([hashtable]$State,[object[]]$Apps)
    $Apps=@($Apps | Where-Object { $null -ne $_ }); if(-not $Apps.Count){ return }
    # 5.28.7 (user: "update all - nothing, update one - nothing"): YUMRAM started without a Windows prompt (the
    # administrator copy, GitHub #16) runs with PATH cut to Windows' own folders, so "winget.exe" alone was not found and
    # the update stopped with only a line of small print. The list was fine - it already used Get-YumWingetPath, which
    # also finds winget in Windows' signed App Installer folder.
    $w=Get-YumWingetPath
    if(-not $w){ throw 'winget (App Installer) was not found. Install "App Installer" from the Microsoft Store, then press Check again.' }
    $State.Busy=$true; $State.BusyStarted=Get-Date
    $prog=[hashtable]::Synchronized(@{Stop=$false;Done=0;Total=$Apps.Count;Current='';Finished=$false;Results=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
    $State.Progress=$prog
    $State.BusyText=('Updating {0} to {1}…' -f $Apps[0].Data.Name,$Apps[0].Data.Available)
    Set-YumUpdateRowState -Row $Apps[0] -State 'Info' -Text 'Updating…'
    $ui=$State.Ui; $ui.UpdateAll.IsEnabled=$false; $ui.Act.IsEnabled=$false
    Update-YumUpdatesList -State $State; Update-YumUpdateBusyUi -State $State
    $ui.Details.Text=('Updating {0} program{1}…' -f $Apps.Count,$(if($Apps.Count -eq 1){''}else{'s'}))
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param([string]$Root,[string]$Winget,$List,$P) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\DeviceUpdates.ps1','Core\StartupDelay.ps1'){ . (Join-Path $Root $m) }   # 5.28.8 (#56): StartupDelay = start winget with your normal rights
        foreach($a in $List){
            if([bool]$P['Stop']){ [void]$P.Results.Add((Get-YumWingetStopResult -Why 'stopped')); $P.Done=[int]$P.Done+1; continue }   # 5.28.5: Stop skips the rest
            $P.Current=[string]$a.Name
            $r=$null
            try{
                if([string]$a.Mode -eq 'install'){ $r=Invoke-YumWingetUpgrade -Winget $Winget -Id ([string]$a.Id) -Source ([string]$a.Source) -Install -Stop $P -Name ([string]$a.Name) }
                else{
                    # 5.28.4 (GitHub #19): immediately before - does the same source still offer the version you reviewed?
                    $pf=Test-YumWingetPreflight -Winget $Winget -Id ([string]$a.Id) -Source ([string]$a.Source) -Version ([string]$a.Version) -Name ([string]$a.Name)
                    if(-not $pf.Ok){ $r=[pscustomobject]@{Code=-1;Hex='REVIEW';InstallerCode=0;Ok=$false;Reboot=$false;TryAdmin=$false;Text=[string]$pf.Text;Review=$true} }
                    else{ $r=Invoke-YumWingetUpgrade -Winget $Winget -Id ([string]$a.Id) -Source ([string]$a.Source) -Version ([string]$a.Version) -Stop $P -Name ([string]$a.Name) }
                }
            }catch{ $r=Get-YumWingetResult -Code -1 }
            [void]$P.Results.Add($r)
            $P.Done=[int]$P.Done+1
        }
        $P.Finished=$true
    }).AddArgument([string]$script:Yum.Root).AddArgument($w).AddArgument(@($Apps | ForEach-Object { [pscustomobject]@{Name=[string]$_.Data.Name;Id=[string]$_.Data.Id;Source=$(if($_.Data.PSObject.Properties['Source']){[string]$_.Data.Source}else{''});Version=$(if([string]$_.Action -eq 'install'){''}else{[string]$_.Data.Available});Mode=$(if([string]$_.Action -eq 'install'){'install'}else{'upgrade'})} })).AddArgument($prog)
    $h=$ps.BeginInvoke()
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(500)
    $t.Tag=@{State=$State;Ps=$ps;Handle=$h;Prog=$prog;Rows=$Apps;Shown=0;Phase='run';Winget=$w;Admin=$null;Final=@{}}
    $t.Add_Tick({param($s,$e)
        $c=$s.Tag; $st=$c.State; $p=$c.Prog
        if($c.Phase -eq 'run'){
            # Mark finished rows and the one now updating (only when it changes - no flicker).
            $n=@($p.Results).Count
            if($n -ne [int]$c.Shown){
                for($i=[int]$c.Shown;$i -lt $n -and $i -lt @($c.Rows).Count;$i++){ $r=$p.Results[$i]
                    if($r.Ok){ Set-YumUpdateRowState -Row $c.Rows[$i] -State 'Info' -Text 'Checking…' }
                    elseif($r.TryAdmin -and -not (Test-YumIsElevated)){ Set-YumUpdateRowState -Row $c.Rows[$i] -State 'Info' -Text 'Needs permission…' }
                    else{ Set-YumUpdateRowState -Row $c.Rows[$i] -State 'Bad' -Text 'Not updated' } }
                if($n -lt @($c.Rows).Count){ $nx=$c.Rows[$n]; Set-YumUpdateRowState -Row $nx -State 'Info' -Text 'Updating…'; $st.BusyText=('Updating {0} to {1}…' -f $nx.Data.Name,$nx.Data.Available) }
                $c.Shown=$n; Update-YumUpdatesList -State $st
            }
            if(-not $c.Handle.IsCompleted){ $st.Ui.Details.Text=('Updating {0} ({1} of {2})…' -f $p.Current,([int]$p.Done+1),$p.Total); Update-YumUpdateBusyUi -State $st; return }
            try{ $c.Ps.EndInvoke($c.Handle) }catch{}; try{ $c.Ps.Dispose() }catch{}
            for($i=0;$i -lt @($c.Rows).Count;$i++){ $c.Final[(Get-YumUpdateRowKey $c.Rows[$i].Data)]=$(if($i -lt @($p.Results).Count){$p.Results[$i]}else{Get-YumWingetResult -Code -1}) }
            # Installers that need administrator rights (per-machine MSI such as OpenOffice): one permission prompt for all.
            $need=@($c.Rows | Where-Object { $r=$c.Final[(Get-YumUpdateRowKey $_.Data)]; -not $r.Ok -and $r.TryAdmin })
            # 5.28.6 (GitHub #37): after Stop, nothing new starts - no administrator retry either.
            if($need.Count -and -not (Test-YumIsElevated) -and -not [bool]$p['Stop']){
                $st.Progress=$null; $st.BusyStarted=Get-Date
                $st.BusyText=('Windows asks for permission to finish {0} update{1}…' -f $need.Count,$(if($need.Count -eq 1){''}else{'s'}))
                $st.Ui.Details.Text=('{0} need administrator rights: {1}. Windows asks for permission once.' -f $need.Count,(($need | ForEach-Object { $_.Data.Name }) -join ', '))
                foreach($r in $need){ Set-YumUpdateRowState -Row $r -State 'Info' -Text 'Updating as admin…' }
                Update-YumUpdatesList -State $st; Update-YumUpdateBusyUi -State $st
                try{ $c.Admin=Start-YumWingetElevated -Ids @($need | ForEach-Object { '{0};{1};{2};{3}' -f [string]$_.Data.Id,$(if($_.Data.PSObject.Properties['Source']){[string]$_.Data.Source}else{''}),$(if([string]$_.Action -eq 'install'){''}else{[string]$_.Data.Available}),$(if([string]$_.Action -eq 'install'){'install'}else{''}) }) -Winget $c.Winget; $c.AdminRows=$need; $c.Phase='admin'; return }
                catch{ foreach($r in $need){ $x=$c.Final[(Get-YumUpdateRowKey $r.Data)]; $c.Final[(Get-YumUpdateRowKey $r.Data)]=[pscustomobject]@{Code=$x.Code;Hex=$x.Hex;InstallerCode=$x.InstallerCode;Ok=$false;Reboot=$false;TryAdmin=$true;Text='It needs administrator rights and Windows'' permission was not given.'} } }
            }
            $c.Phase='verify'
        }
        if($c.Phase -eq 'admin'){
            if(-not $c.Admin.Proc.HasExited){ Update-YumUpdateBusyUi -State $st; return }
            # 5.28.6 (GitHub #37): @(... | ConvertFrom-Json) keeps a JSON array as ONE item in PowerShell 5.1, so with
            # two or more admin retries no result was ever matched. ForEach-Object unrolls it into one item per program.
            $res=@(); try{ $res=@(Get-Content -LiteralPath $c.Admin.ResultFile -Raw | ConvertFrom-Json | ForEach-Object { $_ }); Remove-Item -LiteralPath $c.Admin.ResultFile -Force -ErrorAction SilentlyContinue }catch{}
            foreach($r in @($c.AdminRows)){ $id=[string]$r.Data.Id; $hit=@($res | Where-Object { [string]$_.Id -eq $id }) | Select-Object -First 1
                if($hit){ $c.Final[$id]=Get-YumWingetResult -Code ([int]$hit.Code) -InstallerCode ([int]$hit.InstallerCode) } }
            $c.Phase='verify'
        }
        if($c.Phase -ne 'verify'){ return }
        $s.Stop(); $c.Phase='done'
        # Proof: read the versions again before anything is called updated.
        $st.Progress=$null; $st.BusyStarted=Get-Date; $st.BusyText='Checking the new versions…'; Update-YumUpdateBusyUi -State $st
        $st.Ui.Details.Text='Checking with winget that the new versions are really installed…'
        $st.Verify=$c
        $failedIds=@($c.Rows | Where-Object { $x=$c.Final[(Get-YumUpdateRowKey $_.Data)]; $x -and -not $x.Ok } | ForEach-Object { [string]$_.Data.Id })
        Start-YumUpdatesJob -State $st -Argument @{Winget=$c.Winget;Ids=@($c.Rows | ForEach-Object { [string]$_.Data.Id });Keys=@($c.Rows | ForEach-Object { Get-YumUpdateRowKey $_.Data });Failed=$failedIds} -Work {
            param($a)
            $fresh=Get-YumOutdatedApps; $inst=@{}
            foreach($id in @($a.Ids)){ if(@($fresh.Apps | Where-Object { [string]$_.Id -eq $id }).Count -eq 0){ $inst[$id]=Get-YumWingetInstalledVersion -Winget $a.Winget -Id $id } }
            # 5.28.8 (#56): one build of a .NET runtime - its own installer entry is the proof, never winget's label.
            foreach($k in @($a.Keys)){ $kp=@($k -split '\|'); if($kp.Count -eq 2){ $inst[$k]=Get-YumRuntimeCopyVersion -Id $kp[0] -Arch $kp[1] } }
            # 5.27.0: for updates that failed, the program's official page (from winget's catalogue) and whether Windows waits for a restart.
            $pages=@{}; foreach($id in @($a.Failed)){ $u=Get-YumWingetHomepage -Winget $a.Winget -Id $id; if($u){ $pages[$id]=$u } }
            $restart=$false; try{ . (Join-Path ([string]$script:Yum.Root) 'Core\HealthCheck.ps1'); $restart=Test-YumRestartPending }catch{}
            [pscustomobject]@{Fresh=$fresh;Installed=$inst;Pages=$pages;Restart=$restart}
        } -Done {
            param($st2,$res)
            $c=$st2.Verify; $st2.Verify=$null; $v=$res | Select-Object -First 1
            $fresh=@(); $inst=@{}; if($v){ $fresh=@($v.Fresh.Apps); $inst=$v.Installed }
            $ok=0; $failed=@(); $reboot=$false; $doneRows=@(); $sure=@(); $freshOk=$false
            foreach($r in @($c.Rows)){
                $id=[string]$r.Data.Id; $rk=Get-YumUpdateRowKey $r.Data; $res1=$c.Final[$rk]; $now=$null; if($inst -and $inst.ContainsKey($rk)){ $now=$inst[$rk] }
                # 5.28.4 (GitHub #19): no success without proof. A program from a list counts once WinGet lists it as
                # installed; an update counts once the fresh list no longer offers it (or the version changed). When the
                # fresh list could not be read, a finished installer is "not confirmed", never "updated".
                $isInstall=($r.Data.PSObject.Properties['Mode'] -and [string]$r.Data.Mode -eq 'install')
                $freshOk=($null -ne $v -and [bool]$v.Fresh.Available -and [bool]$v.Fresh.Readable -and [bool]$v.Fresh.Complete)   # 5.29.3 (Q-034): a list read only in part proves nothing
                $out=if($isInstall){ if($null -ne $now -and [string]$now -ne ''){'Installed'}elseif($res1.Ok){'NotVerified'}else{'Failed'} }
                     elseif($freshOk){ Resolve-YumUpdateOutcome -Result $res1 -Id $id -Key $rk -OldVersion ([string]$r.Data.Version) -Fresh $fresh -Installed $now }
                     elseif($null -ne $now -and [string]$now -ne '' -and [string]$now -ne [string]$r.Data.Version){'Updated'}elseif($res1.Ok){'NotVerified'}else{'Failed'}
                try{
                    $src=$(if($r.Data.PSObject.Properties['Source']){[string]$r.Data.Source}else{''}); $pub=''; try{ if($st2['Publishers'] -and $st2.Publishers.ContainsKey($id)){ $pub=[string]$st2.Publishers[$id].Publisher } }catch{}
                    $hOut=$(if($res1.PSObject.Properties['Review'] -and [bool]$res1.Review){'Review'}else{$out})
                    Add-YumAppUpdateHistory @{Id=$id;Name=[string]$r.Data.Name;Source=$src;Publisher=$pub;From=[string]$r.Data.Version;To=[string]$r.Data.Available;Now=$(if($null -ne $now){[string]$now}else{''});Outcome=$hOut;Code=$(if($res1.PSObject.Properties['Hex']){[string]$res1.Hex}else{''});InstallerCode=$(try{[int]$res1.InstallerCode}catch{0});Reboot=$(try{[bool]$res1.Reboot}catch{$false});How='You';Note=[string]$res1.Text}
                    if($out -in 'Updated','Installed'){ [void](Update-YumAppKnown -Id $id -Source $src -Publisher $pub -Trusted) }
                }catch{ try{ Write-YumLogException -Context 'Update history' -Exception $_.Exception }catch{} }
                switch($out){
                    'Updated' { $ok++; $sure+=$rk; if($res1.Reboot){ $reboot=$true }
                        $doneRows+=New-YumUpdateRow -Area 'Program' -Name $r.Data.Name -State 'Good' -StateText 'Updated ' -Text ('{0} -> {1}{2}' -f $r.Data.Version,$(if($now){$now}else{$r.Data.Available}),$(if($res1.Reboot){'  •  restart to finish'}else{''})) -Advice 'winget confirmed the new version is installed.' -Data $r.Data }
                    'NotChanged' { $failed+=$r.Data.Name; $c.Final[$rk]=[pscustomobject]@{Ok=$false;Text='The installer ran, but the installed version did not change. This program updates itself: open it and use its own "check for updates", or get the new version from its website.'} }
                    'Removed' { $failed+=$r.Data.Name; $c.Final[$rk]=[pscustomobject]@{Ok=$false;Text='The old version was removed but the new one did not install. Install it again from the program''s website (or winget install).'}
                        $doneRows+=New-YumUpdateRow -Area 'Program' -Name $r.Data.Name -State 'Bad' -StateText 'Not installed' -Text 'The update removed the old version and did not finish.' -Advice ([string]$c.Final[$rk].Text) -Data $r.Data }
                    'Installed' { $ok++; if($res1.Reboot){ $reboot=$true }
                        foreach($im in @($st2['Imported'])){ if($null -ne $im -and [string]$im.Data.Id -eq $id){ $im.State='Good'; $im.StateText='Installed'; $im.Action=''; $im.Pickable=$false; $im.Selected=$false; $im.Text=('Installed {0}  {1}  {2}' -f $now,[char]0x2022,$im.Data.Source) } } }
                    'NotVerified' { $failed+=$r.Data.Name; $c.Final[$rk]=[pscustomobject]@{Ok=$false;Text='The installer finished, but WinGet could not confirm the new version yet. Press Check again in a minute.'} }
                    default { $failed+=$r.Data.Name }
                }
            }
            # The list: what still waits (with the reason it did not update) + what was confirmed updated.
            $st2.AppsUnread=$(if($freshOk){''}elseif($null -ne $v -and [string]$v.Fresh.Note){[string]$v.Fresh.Note}else{'WinGet did not answer after the update.'})
            $fresh=@(Get-YumProgramsAfterRun -Before @($st2['RawApps']) -Fresh $fresh -FreshOk $freshOk -Confirmed $sure)
            $st2.RawApps=@($fresh); $rows=@(New-YumProgramRows -Apps $fresh -Pinned @($st2['RawPinned']) -Info $(if($st2['Publishers']){$st2.Publishers}else{@{}}))
            $pages=@{}; $restart=$false; try{ if($v){ $pages=$v.Pages; $restart=[bool]$v.Restart } }catch{}
            foreach($row in $rows){ $f=$c.Final[(Get-YumUpdateRowKey $row.Data)]; if($f -and -not $f.Ok){
                $why=[string]$f.Text
                # 5.27.0 (user: "OpenOffice update still not downloading"): installer code 1603 after the administrator retry,
                # with files queued for the next Windows start = restart first. And always a way out: the official page.
                $code=0; try{ $code=[int]$f.InstallerCode }catch{}; $hex=''; try{ $hex=[string]$f.Hex }catch{}
                if($restart -and ($code -in 1603,1618,3010 -or $hex -eq '0x8A150006')){ $why='Windows is waiting for a restart (files are waiting to be replaced), and this installer will not finish until then. Restart the PC, then press Update again.' }
                $row.State='Bad'; $row.StateText=$(if($restart){'Restart first'}else{'Not updated'}); $row.Text=('{0} -> {1} available  •  last try: {2}' -f $row.Data.Version,$row.Data.Available,$why)
                $page=$null; try{ if($pages -and $pages.ContainsKey([string]$row.Data.Id)){ $page=[string]$pages[[string]$row.Data.Id] } }catch{}
                $row.Advice=($why+$(if($page){' If it still does not update, get the new version from the program''s own website (the button) and install it over the old one - your files and settings stay.'}else{''}))
                if($page -and -not $restart){ $row.Action=('open:'+$page); $row.ActionText='Get it from the website ›' }
            } }
            $st2.Apps=@($rows+$doneRows); $st2.Apps=@($st2.Apps+@(Get-YumUnconfirmedRows -RunRows @($c.Rows) -Final $c.Final -Shown $st2.Apps))
            if([string]$st2.AppsUnread){ $st2.Apps=@($st2.Apps+@(New-YumNotCheckedRow -Area Program -Why ([string]$st2.AppsUnread) -Partly ($st2.Apps.Count -gt 0))) }
            if(-not $st2.Apps.Count){ $st2.Apps=@(New-YumUpdateRow -Area 'Program' -Name 'Every program is up to date' -State 'Good' -Text 'winget found no newer versions.' -Advice '' -StateText 'Up to date') }
            foreach($r in @($c.Rows)){ [void]$st2.Picked.Remove([string]$r.Key) }
            $st2.Busy=$false; $st2.Progress=$null; $st2.AppsDone=$true; $st2.LastChecked=Get-Date
            $msg=('{0} of {1} updated (checked).' -f $ok,@($c.Rows).Count); if($reboot){ $msg+=' Restart the PC to finish.' }; if($failed.Count){ $msg+=(' Not updated: {0} - click it to see why.' -f ($failed -join ', ')) }
            $st2.Message=$msg; Update-YumUpdatesList -State $st2; Update-YumUpdateBusyUi -State $st2; Update-YumUpdatesExplanation -State $st2; $st2.Ui.Details.Text=$msg
            try{ Show-YumToast -Text ('{0} of {1} programs updated' -f $ok,@($c.Rows).Count) }catch{}
            try{ Write-YumLog ('Program updates: {0}' -f $msg) }catch{}
            # Ticked driver / firmware updates go next (one Windows permission prompt).
            # 5.28.6 (GitHub #37): not after Stop - a firmware install can restart the PC, and Stop means "nothing more".
            $wu=@($st2['PendingWu'] | Where-Object { $null -ne $_ }); $st2.PendingWu=@()
            if($wu.Count -and [bool]$c.Prog['Stop']){
                $msg+=(' Stopped: the {0} driver / firmware update{1} you ticked did not start - press Update again to install {2}.' -f $wu.Count,$(if($wu.Count -eq 1){''}else{'s'}),$(if($wu.Count -eq 1){'it'}else{'them'}))
                $st2.Message=$msg; $st2.Ui.Details.Text=$msg
                try{ Write-YumLog 'Program updates stopped: the ticked driver / firmware updates were not started.' }catch{}
            }
            elseif($wu.Count){ Start-YumWuInstallRun -State $st2 -Rows $wu }
        }
    })
    $t.Start()
}

function Start-YumWuInstallRun {
    # Driver / firmware updates from the Windows Update catalogue - one or several in one go (Windows asks for
    # administrator permission once). The action button turns into the progress bar while it works.
    param([hashtable]$State,[object[]]$Rows)
    $Rows=@($Rows | Where-Object { $null -ne $_ -and $_.Action -eq 'wu' }); if(-not $Rows.Count){ return }
    $ui=$State.Ui
    $job=Start-YumWuInstall -UpdateIds @($Rows | ForEach-Object { [string]$_.Data.UpdateId })
    $hasFw=@($Rows | Where-Object { $_.Area -eq 'Firmware' }).Count -gt 0
    $State.Busy=$true; $State.WuJob=$job; $ui.Act.IsEnabled=$false; $State.BusyStarted=Get-Date; $State.Progress=$null
    $State.BusyText=$(if($hasFw){'Installing - keep the charger plugged in…'}elseif($Rows.Count -eq 1){'Installing {0}…' -f $Rows[0].Name}else{'Installing {0} driver updates…' -f $Rows.Count})
    foreach($r in $Rows){ Set-YumUpdateRowState -Row $r -State 'Info' -Text 'Installing…' }
    Update-YumUpdatesList -State $State; Update-YumUpdateBusyUi -State $State
    $ui.Details.Text='Downloading and installing through Windows Update…'
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(1); $t.Tag=@{State=$State;Rows=$Rows}
    $t.Add_Tick({param($s,$e) $c=$s.Tag; $st=$c.State; $j=$st.WuJob; if(-not $j.Proc.HasExited){ Update-YumUpdateBusyUi -State $st; return }; $s.Stop(); $st.Busy=$false; Update-YumUpdateBusyUi -State $st
        $res=$null; try{ $res=Get-Content -LiteralPath $j.ResultFile -Raw | ConvertFrom-Json; Remove-Item -LiteralPath $j.ResultFile -Force -ErrorAction SilentlyContinue }catch{}
        $n=@($c.Rows).Count
        $msg=if($null -eq $res){ 'Not installed (administrator permission was not given, or Windows Update stopped).' }elseif([int]$res.Done -gt 0){ '{0} of {1} installed.{2}' -f [int]$res.Done,$n,$(if($res.Reboot){' Restart the PC to finish.'}else{''}) }else{ 'Not installed: {0}' -f $(if([string]$res.Message){[string]$res.Message}else{'Windows Update reported an error.'}) }
        try{ if($null -ne $res -and $res.PSObject.Properties['RestorePoint'] -and [string]$res.RestorePoint){ $msg+=(' '+[string]$res.RestorePoint) } }catch{}   # 5.28.4: restore point before drivers
        try{ if($null -ne $res -and $res.PSObject.Properties['RestorePointError'] -and [string]$res.RestorePointError){ Write-YumLog ('Restore point before a driver update: Windows said: {0}' -f [string]$res.RestorePointError) } }catch{}   # 5.28.9 (H): the raw text for the log only
        $st.Message=$msg; $st.Ui.Details.Text=$msg; try{ Show-YumToast -Text $msg }catch{}
        if($null -ne $res -and [int]$res.Done -ge $n){
            $ids=@($c.Rows | ForEach-Object { [string]$_.Data.UpdateId })
            $st.Devices=@($st.Devices | Where-Object { -not ($_.Action -eq 'wu' -and $ids -contains [string]$_.Data.UpdateId) })
            foreach($k in @($c.Rows | ForEach-Object { $_.Key })){ [void]$st.Picked.Remove($k) }
        } else { foreach($r in $c.Rows){ Set-YumUpdateRowState -Row $r -State 'Warning' -Text 'Update ready' } }
        Update-YumUpdatesList -State $st; Update-YumUpdatesExplanation -State $st
    })
    $t.Start()
}

function Start-YumDriverSearch {
    # 5.28.9 (TODO 66): "Look for a driver in Windows Update" on a graphics line - Windows Update's own driver search,
    # matched to the card, in the background with a time limit (Find-YumDeviceDriverUpdate); the window never waits.
    # Found: the line becomes the driver update (Install = the usual Windows Update install). Not found: says so.
    param([hashtable]$State,$Row)
    if($null -eq $Row -or [bool]$State['Busy']){ return }
    $ui=$State.Ui
    $State.Busy=$true; $State.BusyStarted=Get-Date; $State.Progress=$null; $State.DriverSearchRow=$Row
    $State.BusyText='Asking Windows Update for a newer driver…'
    try{
        Set-YumUpdateRowState -Row $Row -State 'Info' -Text 'Looking…'
        $ui.Details.Text=('Looking in Windows Update for a newer driver for {0}…' -f $Row.Data.Name)
        Update-YumUpdatesList -State $State; Update-YumUpdateBusyUi -State $State
        # The bar's clock keeps moving while Windows Update searches.
        $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(1); $t.Tag=$State
        $t.Add_Tick({param($s,$e) if($null -eq $s.Tag['DriverSearchRow']){ $s.Stop(); return }; try{ Update-YumUpdateBusyUi -State $s.Tag }catch{} })
        $t.Start()
        Start-YumUpdatesJob -State $State -Argument $Row.Data -Work { param($a) Find-YumDeviceDriverUpdate -Device $a } -Done {
            param($st,$res)
            $row=$st['DriverSearchRow']; $st.DriverSearchRow=$null
            $x=$res | Select-Object -First 1
            if($null -eq $x){ $x=[pscustomobject]@{Found=$false;Answered=$false;Update=$null;Text='The search stopped before Windows Update answered.'} }
            $st.Devices=@(Set-YumDriverSearchResult -Rows @($st.Devices) -Row $row -Result $x)
            $st.Busy=$false; $st.Message=[string]$x.Text; $st.Ui.Details.Text=[string]$x.Text
            try{ Write-YumLog ('Updates page: driver search for {0}: {1}' -f $(if($row){$row.Name}else{'?'}),$x.Text) }catch{}
            Update-YumUpdatesList -State $st; Update-YumUpdateBusyUi -State $st; Update-YumUpdatesExplanation -State $st
        }
    }catch{
        $State.Busy=$false; $State.DriverSearchRow=$null
        Set-YumUpdateRowState -Row $Row -State 'Info' -Text 'Not checked'
        Update-YumUpdatesList -State $State; Update-YumUpdateBusyUi -State $State
        throw
    }
}

function Invoke-YumPageRevisit {
    # 5.24.0 (user: "update amount changes so dont have to click check again every time"): coming back to a page
    # whose results are old reads them again by itself.
    param([string]$Key)
    if($Key -eq 'Security'){ $sec=$script:Yum.Pages['Security']; if($null -ne $sec){ [void](Update-YumSecurityLive -State $sec.Window.Tag) }; return }   # 5.29.3 (Q-022)
    if($Key -eq 'Intelligence'){ $ip=$script:Yum.Pages['Intelligence']; if($null -ne $ip){ Show-YumKeepRepair -State $ip.Window.Tag; Show-YumPartNotices -State $ip.Window.Tag }; return }   # 5.29.3 (Q-140)
    if($Key -ne 'Updates'){ return }
    $pg=$script:Yum.Pages['Updates']; if($null -eq $pg -or $null -eq $pg.Window.Tag){ return }
    $st=$pg.Window.Tag
    if([bool]$st['Busy'] -or [int]$st['Jobs'] -gt 0){ return }
    $last=$st['LastChecked']; if($null -eq $last -or ((Get-Date)-[datetime]$last).TotalMinutes -ge 20){ $st.Progress=$null; Start-YumUpdatesLoad -State $st }
}

function Invoke-YumUpdatesBackground {
    # 5.24.0: the Updates badge in the sidebar stays current without opening the page - every 4 hours (first one
    # 3 minutes after start) YUMRAM asks winget and Windows Update, read-only, in the background. An open Updates page
    # re-reads itself every 4 hours too. Never during a game; off with the switch in Settings > Privacy and data
    # (UpdatesAutoCheck; 5.29.3, D-046: before, the setting existed but no page offered it).
    # 5.28.4 (GitHub #19): automatic program updates - only when you turned them on (Updates page), at most once a day,
    # only while you are away (Test-YumAutoAppUpdateConditions). Every attempt goes into the history.
    try{
        $ab=$script:Yum['AppAutoBg']
        if($ab -and $ab.Handle){
            if($ab.Handle.IsCompleted){
                $r=$null; try{ $r=@($ab.Ps.EndInvoke($ab.Handle)) | Select-Object -First 1 }catch{}; try{ $ab.Ps.Dispose() }catch{}
                $script:Yum['AppAutoBg']=@{Handle=$null;Tried=(Get-Date)}
                try{ Write-YumAppUpdateJson 'app-update-auto.json' ([pscustomobject]@{LastRun=(Get-Date).ToUniversalTime().ToString('o');Open=@($(if($r){$r.Open}));CantTell=@($(if($r){$r.CantTell}));New=@($(if($r){$r.New}));Failed=@($(if($r){$r.Failed}))}) }catch{}
                try{ $pg=$script:Yum.Pages['Updates']; if($pg -and $pg.Window.Tag){ Update-YumAutoUpdateNote -State $pg.Window.Tag } }catch{}
                if($r -and @($r.Updated).Count){ try{ Show-YumToast -Text ([string]$r.Text) }catch{}; try{ Write-YumLog ('Automatic program updates: {0}' -f $r.Text) }catch{} }
            }
        } elseif([bool]$script:Yum.Config['AppAutoUpdate']){
            $tried=$(if($ab){$ab.Tried}else{$null})
            if($null -eq $tried -or ((Get-Date)-[datetime]$tried).TotalMinutes -ge 15){
                $script:Yum['AppAutoBg']=@{Handle=$null;Tried=(Get-Date)}
                $last=$null; try{ $o=Read-YumAppUpdateJson 'app-update-auto.json' $null; if($o -and $o.PSObject.Properties['LastRun']){ $last=[datetime]::Parse([string]$o.LastRun,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) } }catch{}
                $pg=$script:Yum.Pages['Updates']; $busy=($pg -and $pg.Window.Tag -and [bool]$pg.Window.Tag['Busy'])
                if(-not $busy -and ($null -eq $last -or ((Get-Date)-$last).TotalHours -ge 20) -and (Test-YumAutoAppUpdateConditions).Ok -and (Get-YumWingetPath)){
                    $ps=[powershell]::Create()
                    [void]$ps.AddScript({ param([string]$Root,$Y) try{ [void][YumRamBackground]::Enter() }catch{};
                        foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\DeviceUpdates.ps1','Core\HealthCheck.ps1'){ . (Join-Path $Root $m) }
                        $script:Yum=$Y
                        Invoke-YumAutoAppUpdates -Winget (Get-YumWingetPath) }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum)
                    $script:Yum['AppAutoBg']=@{Handle=$ps.BeginInvoke();Ps=$ps;Tried=(Get-Date)}
                    try{ Write-YumLog 'Automatic program updates started (you are away).' }catch{}
                }
            }
        }
    }catch{}
    try{
        $bg=$script:Yum['UpdatesBg']
        if($bg -and $bg.Handle){
            if(-not $bg.Handle.IsCompleted){ return }
            $r=$null; try{ $r=@($bg.Ps.EndInvoke($bg.Handle)) | Select-Object -First 1 }catch{}; try{ $bg.Ps.Dispose() }catch{}
            $script:Yum['UpdatesBg']=@{Handle=$null;Ps=$null;Checked=(Get-Date);Count=$(if($r){[int]$r}else{-1})}
            try{ $script:Yum['NavBadgeRefresh']=[datetime]::MinValue; Update-YumNavBadges }catch{}
            return
        }
        if($null -eq $script:Yum['StartedAt']){ $script:Yum['StartedAt']=Get-Date }
        # Off: nothing is asked, and no old number stays next to Updates. Switched on again, it looks at the next turn.
        if($script:Yum.Config['UpdatesAutoCheck'] -eq $false){ if($bg){ $script:Yum['UpdatesBg']=$null; $script:Yum['NavBadgeRefresh']=[datetime]::MinValue }; return }
        if(((Get-Date)-[datetime]$script:Yum['StartedAt']).TotalMinutes -lt 3){ return }
        if((Get-YumGamePidToProtect -Snapshot $script:Yum.Snapshot) -gt 0){ return }
        $pg=$script:Yum.Pages['Updates']
        if($pg -and $pg.Window.Tag){ $st=$pg.Window.Tag; $last=$st['LastChecked']; if(-not [bool]$st['Busy'] -and [int]$st['Jobs'] -eq 0 -and $last -and ((Get-Date)-[datetime]$last).TotalHours -ge 4){ Start-YumUpdatesLoad -State $st }; return }
        if($bg -and $bg.Checked -and ((Get-Date)-[datetime]$bg.Checked).TotalHours -lt 4){ return }
        $ps=[powershell]::Create()
        [void]$ps.AddScript({ param([string]$Root,$Y) try{ [void][YumRamBackground]::Enter() }catch{};
            foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\DeviceUpdates.ps1'){ . (Join-Path $Root $m) }
            $script:Yum=$Y
            # 5.28.4 (#19): programs you put on hold are not counted.
            $n=0; try{ $hl=@(Get-YumAppHolds); $n+=@((Get-YumOutdatedApps).Apps | Where-Object { $null -eq (Get-YumAppHold -App $_ -Holds $hl) }).Count }catch{}
            try{ $o=Get-YumWindowsUpdateOffers; if($o.Available){ $n+=@($o.Items | Where-Object { $_.Kind -in 'Driver','Firmware' }).Count } }catch{}
            $n }).AddArgument([string]$script:Yum.Root).AddArgument($script:Yum)
        $script:Yum['UpdatesBg']=@{Handle=$ps.BeginInvoke();Ps=$ps;Checked=(Get-Date);Count=$(if($bg){[int]$bg.Count}else{-1})}
    }catch{}
}

function Set-YumUpdatesPickAll {
    param([hashtable]$State,[bool]$On)
    foreach($r in @(@($State.Apps)+@($State.Devices)+@($State['Imported']) | Where-Object { $null -ne $_ -and [bool]$_.Pickable })){ $r.Selected=$On; if($On){ $State.Picked[[string]$r.Key]=$true }else{ [void]$State.Picked.Remove([string]$r.Key) } }
    Update-YumUpdatesList -State $State
}

# 5.28.7: an update that cannot start says so where you look - the status line, a notice and the log (it was the
# status line only, easy to miss: "update all - nothing"). Nothing is left marked as busy.
function Show-YumUpdatesFailure {
    param([hashtable]$State,[Exception]$Exception)
    $m=('Update not started: {0}' -f $Exception.Message)
    try{ if([bool]$State['Busy'] -and $null -eq $State['Progress'] -and $null -eq $State['WuJob']){ $State.Busy=$false } }catch{}
    try{ $State.Message=$m; $State.Ui.Details.Text=$m }catch{}
    try{ Show-YumToast -Text $m -Kind Warn -Seconds 7 }catch{}   # QA #43: a warning, long enough to read
    try{ Write-YumLog ('Updates page: {0}' -f $m) }catch{}
}

function Invoke-YumUpdatesAction {
    param([hashtable]$State)
    $ui=$State.Ui; $r=$ui.Items.SelectedItem; if($null -eq $r){return}
    $a=[string]$r.Action
    try{
        if($a -like 'open:*'){ Start-Process $a.Substring(5); return }
        switch($a){
            # 5.28.4 (#19): a held program back in the list; a changed publisher you have checked; a program from a list.
            'resume' { Remove-YumAppHold -Id ([string]$r.Data.Id) -Source ([string]$r.Data.Source); Update-YumProgramRowsFromState -State $State; Update-YumUpdatesList -State $State; $ui.Details.Text=('{0} is offered for updates again.' -f $r.Data.Name) }
            'trust' {
                $i=$null; try{ $i=$State.Publishers[[string]$r.Data.Id] }catch{}
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("The publisher of {0} changed:`n`n  before: {1}`n  now: {2}`n`nUpdate it anyway? Only say OK if you checked that this is the same program from its real maker." -f $r.Data.Name,$(if($i){$i.Previous}else{'?'}),$(if($i){$i.Publisher}else{'?'})),'YUMRAM - Publisher changed',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Warning)
                if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
                if($i){ [void](Update-YumAppKnown -Id ([string]$r.Data.Id) -Source ([string]$r.Data.Source) -Publisher ([string]$i.Publisher) -AcceptPublisher); $i.State='Same' }
                $r.Action='update'; Start-YumProgramUpdates -State $State -Apps @($r)
            }
            'install' {
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Install {0} from {1}?`n`nWinGet downloads the newest version from the maker and installs it quietly." -f $r.Data.Id,$r.Data.Source),'YUMRAM - Install',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumProgramUpdates -State $State -Apps @($r) }
            }
            'update' {
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Update {0} from {1} to {2}?`n`nwinget downloads the official installer and runs it quietly. The program may close while it updates." -f $r.Data.Name,$r.Data.Version,$r.Data.Available),'YUMRAM - Update program',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumProgramUpdates -State $State -Apps @($r) }
            }
            'wu' {
                $isFw=($r.Area -eq 'Firmware')
                $text=if($isFw){"Install this firmware update?`n`n{0}`n`nPlug in the charger and save your work. Do not turn the PC off while it installs; it will probably restart. Windows asks for administrator permission first." -f $r.Name}else{ Get-YumDriverInstallText -Row $r }   # 5.28.9 (CEO): its name, version and device first
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,$text,'YUMRAM - Install update',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumWuInstallRun -State $State -Rows @($r) }
            }
            'wusearch' { Start-YumDriverSearch -State $State -Row $r }
        }
    }catch{ Show-YumUpdatesFailure -State $State -Exception $_.Exception }
}

function Show-YumUpdates {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Updates.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'ActStop','ListTitle','History','HoldPanel','HoldVersion','HoldAlways','AutoUpdate','AutoNote','ExportList','ImportList','Items','Reload','UpdateAll','UpdatePicked','PickAll','AdminPill','AdminText','SumApps','SumDrivers','SumFirmware','SumWindows','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Act','ActBusy','ActBusyText','ActBusyBar','ActBusyCount','Close','Details'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "Updates page control missing: $n" } }
        $state=@{Window=$window;Ui=$ui;Apps=@();ShowHistory=$false;Imported=@();RawApps=$null;RawPinned=@();Publishers=@{};Devices=@();AppsDone=$null;DevicesDone=$null;AppsAvailable=$true;AppsUnread='';DevicesUnread='';Busy=$false;Jobs=0;Progress=$null;Message='';WuJob=$null;BusyText='';BusyStarted=(Get-Date);Picked=@{};PendingWu=@()}
        $window.Tag=$state
        foreach($c in 'Items','Reload','UpdateAll','UpdatePicked','PickAll','Act','Close'){ $ui[$c].Tag=$state }
        if(Test-YumIsElevated){ $ui.AdminPill.Visibility='Collapsed' }else{ $ui.AdminText.Text='Drivers and firmware ask Windows for permission' }
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumUpdatesExplanation -State $s.Tag }catch{} })
        $ui.Act.Add_Click({param($s,$e) try{ Invoke-YumUpdatesAction -State $s.Tag }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ if(-not [bool]$s.Tag.Busy){ $s.Tag.Progress=$null; Start-YumUpdatesLoad -State $s.Tag } }catch{} })
        $ui.Items.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $cb=$e.OriginalSource; if($cb -is [System.Windows.Controls.CheckBox]){ $st=$s.Tag; $k=[string]$cb.Tag
                if([bool]$cb.IsChecked){ $st.Picked[$k]=$true }else{ [void]$st.Picked.Remove($k) }
                foreach($r in @(@($st.Apps)+@($st.Devices)+@($st['Imported']))){ if($null -ne $r -and [string]$r.Key -eq $k){ $r.Selected=[bool]$cb.IsChecked } }
                $sel=@(@($st.Apps)+@($st.Devices)+@($st['Imported']) | Where-Object { $null -ne $_ -and [bool]$_.Pickable -and [bool]$_.Selected }).Count
                $st.Ui.UpdatePicked.Content=$(if($sel){'Update selected ({0})' -f $sel}else{'Update selected'}); $st.Ui.UpdatePicked.IsEnabled=($sel -gt 0 -and -not [bool]$st.Busy)
                $all=@(@($st.Apps)+@($st.Devices)+@($st['Imported']) | Where-Object { $null -ne $_ -and [bool]$_.Pickable }).Count; $st.Ui.PickAll.IsChecked=($all -gt 0 -and $sel -eq $all) } }catch{} })
        $ui.PickAll.Add_Click({param($s,$e) try{ Set-YumUpdatesPickAll -State $s.Tag -On ([bool]$s.IsChecked) }catch{} })
        $ui.UpdatePicked.Add_Click({param($s,$e) try{
            $st=$s.Tag; if($st.Busy){ return }
            $rows=@(@($st.Apps)+@($st.Devices)+@($st['Imported']) | Where-Object { $null -ne $_ -and [bool]$_.Pickable -and [bool]$_.Selected })
            if(-not $rows.Count){ return }
            $apps=@($rows | Where-Object { $_.Action -in 'update','install' }); $wu=@($rows | Where-Object { $_.Action -eq 'wu' })
            $fw=@($wu | Where-Object { $_.Area -eq 'Firmware' }).Count
            $txt=("Install {0} update{1}?`n`n{2}{3}`n`nPrograms update one after another, quietly (winget); drivers and firmware install together afterwards (Windows asks for permission once).{4}" -f $rows.Count,$(if($rows.Count -eq 1){''}else{'s'}),(($rows | Select-Object -First 14 | ForEach-Object { '• '+$(if($_.Action -eq 'wu' -and $_.Area -eq 'Driver'){ Get-YumDriverUpdateLabel -Row $_ }else{ $_.Name }) }) -join "`n"),$(if($rows.Count -gt 14){"`n• …and {0} more" -f ($rows.Count-14)}else{''}),$(if($fw){"`n`nFirmware: plug in the charger and do not turn the PC off; it will probably restart."}else{''}))
            $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,$txt,'YUMRAM - Update selected',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
            if($apps.Count){ $st.PendingWu=$wu; Start-YumProgramUpdates -State $st -Apps $apps } else { Start-YumWuInstallRun -State $st -Rows $wu } }catch{ Show-YumUpdatesFailure -State $s.Tag -Exception $_.Exception } })
        # 5.28.5: Stop ends the program now updating (winget) and skips the rest.
        if($ui['ActStop']){ $ui.ActStop.Tag=$state; $ui.ActStop.Add_Click({param($s,$e) try{ $p=$s.Tag['Progress']; if($null -ne $p){ $p['Stop']=$true; $s.IsEnabled=$false; $s.Content='Stopping…'; $s.Tag.Ui.Details.Text='Stopping - the program now being updated is ended, the rest are skipped.' } }catch{} }) }
        $ui.UpdateAll.Add_Click({param($s,$e) try{
            $st=$s.Tag; $apps=@($st.Apps | Where-Object { $_.Action -eq 'update' }); if(-not $apps.Count -or $st.Busy){ return }
            $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Update {0} programs now?`n`n{1}`n`nOne after another, quietly, with the official installers (winget). Programs may close while they update." -f $apps.Count,(($apps | Select-Object -First 12 | ForEach-Object { '• '+$_.Name }) -join "`n")),'YUMRAM - Update all programs',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumProgramUpdates -State $st -Apps $apps } }catch{ Show-YumUpdatesFailure -State $s.Tag -Exception $_.Exception } })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        # 5.28.4 (GitHub #19): history, holds, automatic updates (off by default) and program lists.
        foreach($c in 'History','HoldVersion','HoldAlways','AutoUpdate','ExportList','ImportList'){ if($null -ne $ui[$c]){ $ui[$c].Tag=$state } }
        $ui.History.Add_Click({param($s,$e) try{ $st=$s.Tag; $st.ShowHistory=-not [bool]$st['ShowHistory']; Update-YumUpdatesList -State $st; $st.Ui.Details.Text=$(if($st.ShowHistory){'Program updates YUMRAM ran on this PC, newest first. "Updated" means WinGet confirmed the new version afterwards.'}else{''}) }catch{} })
        $hold={param($s,$e) try{ $st=$s.Tag; $r=$st.Ui.Items.SelectedItem; if($null -eq $r -or $null -eq $r.Data){ return }
            $always=($s.Name -eq 'HoldAlways')
            Set-YumAppHold -Id ([string]$r.Data.Id) -Source ([string]$r.Data.Source) -Mode $(if($always){'Always'}else{'Version'}) -Version ([string]$r.Data.Available) -Name ([string]$r.Data.Name)
            [void]$st.Picked.Remove([string]$r.Key); Update-YumProgramRowsFromState -State $st; Update-YumUpdatesList -State $st
            $st.Ui.Details.Text=$(if($always){'{0} will be left as it is. Select it to update it again.' -f $r.Data.Name}else{'Version {0} of {1} is skipped. A newer version will be offered.' -f $r.Data.Available,$r.Data.Name}) }catch{ try{Write-YumLogException -Context 'Updates: skip or keep' -Exception $_.Exception}catch{}; $s.Tag.Ui.Details.Text=('Not done. {0}' -f (ConvertTo-YumPlainError $_)) } }
        $ui.HoldVersion.Add_Click($hold); $ui.HoldAlways.Add_Click($hold)
        $ui.AutoUpdate.IsChecked=[bool]$script:Yum.Config['AppAutoUpdate']
        $ui.AutoUpdate.Add_Click({param($s,$e) try{
            $on=[bool]$s.IsChecked
            if($on){
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,"Update programs automatically while you are away?`n`n- Only programs you have updated with YUMRAM before, from the same source and the same publisher.`n- Never programs on hold, programs that are open (or where YUMRAM can't tell), or anything that needs you to accept new terms.`n- Only when you have been away from the PC for 10 minutes, on mains power and not during a game.`n`nEverything is in History. You can turn this off here any time.",'YUMRAM - Automatic program updates',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -ne [System.Windows.MessageBoxResult]::OK){ $s.IsChecked=$false; return }
            }
            Update-YumConfigValue -Name AppAutoUpdate -Value $on; Update-YumAutoUpdateNote -State $s.Tag } catch{} })
        $ui.ExportList.Add_Click({param($s,$e) try{
            $st=$s.Tag; $w=Get-YumWingetPath; if(-not $w){ $st.Ui.Details.Text='WinGet (App Installer) is not on this PC.'; return }
            $dlg=New-Object Microsoft.Win32.SaveFileDialog; $dlg.Filter='Program list (*.json)|*.json'; $dlg.FileName=('Programs {0}.json' -f (Get-Date -Format 'yyyy-MM-dd')); $dlg.InitialDirectory=[Environment]::GetFolderPath('Desktop')
            if(-not $dlg.ShowDialog($st.Window)){ return }
            $st.Ui.Details.Text='Saving the program list...'
            Start-YumUpdatesJob -State $st -Argument @{Winget=$w;Path=$dlg.FileName} -Work { param($a) Export-YumWingetList -Winget $a.Winget -Path $a.Path } -Done { param($st2,$res) $r=$res | Select-Object -First 1; $st2.Ui.Details.Text=$(if($r -and $r.Ok){'{0} Open it on the new PC with "Install from a list".' -f $r.Text}elseif($r){'Not saved: '+$r.Text}else{'Not saved.'}) }
        }catch{ try{Write-YumLogException -Context 'Updates: skip or keep' -Exception $_.Exception}catch{}; $s.Tag.Ui.Details.Text=('Not done. {0}' -f (ConvertTo-YumPlainError $_)) } })
        $ui.ImportList.Add_Click({param($s,$e) try{
            $st=$s.Tag; $w=Get-YumWingetPath; if(-not $w){ $st.Ui.Details.Text='WinGet (App Installer) is not on this PC.'; return }
            $dlg=New-Object Microsoft.Win32.OpenFileDialog; $dlg.Filter='Program list (*.json)|*.json'; $dlg.InitialDirectory=[Environment]::GetFolderPath('Desktop')
            if(-not $dlg.ShowDialog($st.Window)){ return }
            $st.Ui.Details.Text='Reading the list and what is installed here...'
            Start-YumUpdatesJob -State $st -Argument @{Winget=$w;Path=$dlg.FileName} -Work { param($a) Read-YumWingetImport -Path $a.Path -Sources @(Get-YumWingetSources -Winget $a.Winget) -Installed (Get-YumWingetInstalledIds -Winget $a.Winget) } -Done {
                param($st2,$res) $r=$res | Select-Object -First 1
                if($null -eq $r -or -not $r.Ok){ $st2.Ui.Details.Text=('Not read: {0}' -f $(if($r){$r.Text}else{'the list could not be read.'})); return }
                $rows=@(); foreach($p in @($r.Packages)){
                    $data=[pscustomobject]@{Name=[string]$p.Id;Id=[string]$p.Id;Version='';Available='newest';Source=[string]$p.Source;Truncated=$false;Mode='install'}
                    if([bool]$p.Installed){ $rows+=New-YumUpdateRow -Area 'Install' -Name $p.Id -State 'Good' -StateText 'Installed' -Text ('Already on this PC  {0}  {1}' -f [char]0x2022,$p.Source) -Advice '' -Data $data }
                    else{ $rw=New-YumUpdateRow -Area 'Install' -Name $p.Id -State 'Info' -StateText 'From your list' -Text ('Not installed  {0}  {1} from {2}' -f [char]0x2022,$p.Id,$p.Source) -Advice ('Tick it and press Update selected, or press Install. WinGet installs the newest version of exactly {0} from {1}. Nothing from the list is installed without you choosing it.' -f $p.Id,$p.Source) -Action 'install' -ActionText 'Install' -Data $data; $rw.Pickable=$true; $rows+=$rw }
                }
                $st2.Imported=$rows; $st2.ShowHistory=$false; Update-YumUpdatesList -State $st2
                $n=@($rows | Where-Object { $_.Action -eq 'install' }).Count
                $st2.Ui.Details.Text=('{0} programs in the list, {1} not on this PC yet - tick the ones to install.{2}' -f @($rows).Count,$n,$(if(@($r.Problems).Count){' '+(@($r.Problems) -join ' ')}else{''}))
            }
        }catch{ try{Write-YumLogException -Context 'Updates: skip or keep' -Exception $_.Exception}catch{}; $s.Tag.Ui.Details.Text=('Not done. {0}' -f (ConvertTo-YumPlainError $_)) } })
        Start-YumUpdatesLoad -State $state
        if(-not (Enter-YumPage -Key 'Updates' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Updates' -ErrorInfo $_ -Context 'Updates page failed' -OnRetry { Show-YumUpdates }) }   # 5.28.9 (TODO 174)
}
