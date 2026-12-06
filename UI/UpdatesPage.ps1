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

function Update-YumUpdatesList {
    param([hashtable]$State)
    $ui=$State.Ui
    $rows=@(@($State.Apps)+@($State.Devices) | Where-Object { $null -ne $_ })
    $rank=@{Bad=0;Warning=1;Info=2;Good=3}
    # Waiting updates first - firmware, then drivers, then Windows, then programs - then the information lines.
    $kind=@{Firmware=0;Driver=1;Windows=2;Program=3}
    # A row that is updating / just updated keeps its place (its colour changes, not its position).
    $rows=@($rows | Sort-Object @{Expression={ if([string]$_.Action -in 'update','wu'){ 1 }else{ $rank[[string]$_.State] } }},@{Expression={ $kind[[string]$_.Area] }},@{Expression={ [array]::IndexOf($rows,$_) }})
    $sel=$ui.Items.SelectedItem
    foreach($r in $rows){ try{ if([bool]$r.Pickable){ $r.Selected=[bool]$State.Picked.ContainsKey([string]$r.Key) } }catch{} }
    $ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=$rows
    $pick=@($rows | Where-Object { [bool]$_.Pickable }); $chosen=@($pick | Where-Object { [bool]$_.Selected })
    $ui.UpdatePicked.Content=$(if($chosen.Count){'Update selected ({0})' -f $chosen.Count}else{'Update selected'}); $ui.UpdatePicked.IsEnabled=($chosen.Count -gt 0 -and -not [bool]$State['Busy'])
    $ui.PickAll.IsChecked=($pick.Count -gt 0 -and $chosen.Count -eq $pick.Count); $ui.PickAll.IsEnabled=($pick.Count -gt 0 -and -not [bool]$State['Busy'])
    if($null -ne $sel){ foreach($r in $rows){ if([string]$r.Name -eq [string]$sel.Name -and [string]$r.Area -eq [string]$sel.Area){ $ui.Items.SelectedItem=$r; break } } }
    $ui.SumApps.Text=if($null -eq $State['AppsDone']){'checking…'}elseif(-not $State.AppsAvailable){'—'}else{('{0}' -f @($State.Apps | Where-Object { $_.Action -eq 'update' -and $_.StateText -ne 'Updated ' }).Count)}
    $drv=@($State.Devices | Where-Object { $_.Area -eq 'Driver' -and $_.Action -eq 'wu' }).Count
    $fw=@($State.Devices | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -eq 'wu' }).Count
    $bios=$State.Devices | Where-Object { $_.Area -eq 'Firmware' -and $_.Action -ne 'wu' } | Select-Object -First 1
    $ui.SumDrivers.Text=if($null -eq $State['DevicesDone']){'checking…'}else{('{0}' -f $drv)}
    $ui.SumFirmware.Text=if($null -eq $State['DevicesDone']){'checking…'}elseif($fw){('{0} update{1}' -f $fw,$(if($fw -eq 1){''}else{'s'}))}elseif($bios){('{0}' -f $bios.Data.BiosVersion)}else{'—'}
    $win=$State.Devices | Where-Object { $_.Area -eq 'Windows' } | Select-Object -First 1
    $ui.SumWindows.Text=if($null -eq $State['DevicesDone']){'checking…'}elseif($win){('{0} waiting' -f @($win.Data).Count)}else{'Up to date'}
    $ui.UpdateAll.IsEnabled=(-not [bool]$State['Busy']) -and (@($State.Apps | Where-Object { $_.Action -eq 'update' }).Count -gt 0)
    if(-not [bool]$State['Busy'] -and -not [string]$State['Message']){
        $parts=@()
        $parts+=$(if($null -eq $State['AppsDone']){'looking for program updates…'}elseif($State.AppsAvailable){'{0} programs can be updated' -f @($State.Apps | Where-Object { $_.Action -eq 'update' }).Count}else{'program updates: winget is not installed'})
        $parts+=$(if($null -eq $State['DevicesDone']){'asking Windows Update for drivers and firmware…'}elseif([string]$State['DevicesNote']){'drivers: '+[string]$State.DevicesNote}else{'{0} driver and {1} firmware updates' -f $drv,$fw})
        $ui.Details.Text=('{0}  •  {1:T}' -f ($parts -join '  •  '),(Get-Date))
    }
}

function Start-YumUpdatesLoad {
    param([hashtable]$State)
    $State.Apps=@(); $State.Devices=@(); $State.AppsDone=$null; $State.DevicesDone=$null; $State.AppsAvailable=$true; $State.DevicesNote=''; $State.Message=''
    Update-YumUpdatesList -State $State
    Start-YumUpdatesJob -State $State -Work { param($a) Get-YumOutdatedApps } -Done {
        param($st,$res)
        $r=$res | Select-Object -First 1; if($null -eq $r){ $r=[pscustomobject]@{Available=$false;Apps=@();Note='The program check stopped.'} }; $st.AppsDone=$true; $st.AppsAvailable=[bool]$r.Available
        $st.Apps=@(New-YumProgramRows -Apps $r.Apps); $st.LastChecked=Get-Date
        if(-not $st.AppsAvailable){ $st.Apps=@(New-YumUpdateRow -Area 'Program' -Name 'Program updates need winget' -State 'Info' -Text 'winget (App Installer) is not on this PC.' -Advice 'winget is free and open source. Install "App Installer" from the Microsoft Store to let YUMRAM update programs.' -Action 'open:https://apps.microsoft.com/detail/9NBLGGH4NNS1' -ActionText 'Get App Installer ›') }
        elseif(-not $st.Apps.Count){ $st.Apps=@(New-YumUpdateRow -Area 'Program' -Name 'Every program is up to date' -State 'Good' -Text 'winget found no newer versions.' -Advice 'Programs winget does not know (some games and tools) update themselves.' -StateText 'Up to date') }
        Update-YumUpdatesList -State $st
    }
    Start-YumUpdatesJob -State $State -Work { param($a) [pscustomobject]@{Offers=(Get-YumWindowsUpdateOffers);Firmware=(Get-YumFirmwareInfo);Gpus=@(Get-YumGraphicsDrivers)} } -Done {
        param($st,$res)
        $r=$res | Select-Object -First 1; $st.DevicesDone=$true; if($null -eq $r){ $st.DevicesNote='the check stopped - press Check again'; Update-YumUpdatesList -State $st; return }
        $st.DevicesNote=if(-not $r.Offers.Available){[string]$r.Offers.Note}else{''}
        $st.Devices=@(ConvertTo-YumDeviceUpdateRows -Offers $r.Offers -Firmware $r.Firmware -Gpus $r.Gpus)
        if($r.Offers.Available -and -not @($st.Devices | Where-Object { $_.Action -eq 'wu' }).Count){ $st.Devices=@(@(New-YumUpdateRow -Area 'Driver' -Name 'No driver or firmware updates waiting' -State 'Good' -Text 'Windows Update''s hardware catalogue has nothing newer for this PC.' -Advice 'The graphics driver and BIOS lines below show what you have; the makers'' pages may have newer versions sooner.' -StateText 'Up to date')+$st.Devices) }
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
    Update-YumUpdateBusyUi -State $State
}

function Update-YumUpdateBusyUi {
    # 5.19.1 (user: the "Update to ..." button should turn into a loading bar showing the update): while something
    # installs, the action button is replaced by a bar with what is being installed, "n of N" and the time so far.
    param([hashtable]$State)
    $ui=$State.Ui
    if(-not [bool]$State['Busy']){ if($ui.ActBusy.Visibility -ne 'Collapsed'){ $ui.ActBusy.Visibility='Collapsed' }; return }
    $ui.Act.Visibility='Collapsed'; $ui.ActBusy.Visibility='Visible'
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
    # Rows for programs winget can update (from Get-YumOutdatedApps).
    param([object[]]$Apps)
    return @(@($Apps) | Where-Object { $null -ne $_ } | ForEach-Object { New-YumUpdateRow -Area 'Program' -Name $_.Name -State 'Warning' -Text ('{0} -> {1} available' -f $_.Version,$_.Available) -Advice 'winget downloads the official installer from the program''s publisher and runs it quietly. Your settings stay. The program may close while it updates. Programs installed for all users may ask Windows for permission.' -Action 'update' -ActionText ('Update to {0}' -f $_.Available) -Data $_ })
}

function Start-YumProgramUpdates {
    # 5.24.0: one or more winget updates, one after another, in the background. Then (1) the ones that failed for lack
    # of administrator rights are retried together behind ONE Windows permission prompt, and (2) the installed versions
    # are read again - a row only says "Updated " once winget confirms the new version (user: "wait for response
    # before confirming updates completion"). Failures say why, in plain words.
    param([hashtable]$State,[object[]]$Apps)
    $Apps=@($Apps | Where-Object { $null -ne $_ }); if(-not $Apps.Count){ return }
    $w=(Get-Command winget.exe -ErrorAction Stop).Source
    $State.Busy=$true; $State.BusyStarted=Get-Date
    $prog=[hashtable]::Synchronized(@{Done=0;Total=$Apps.Count;Current='';Finished=$false;Results=[System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))})
    $State.Progress=$prog
    $State.BusyText=('Updating {0} to {1}…' -f $Apps[0].Data.Name,$Apps[0].Data.Available)
    Set-YumUpdateRowState -Row $Apps[0] -State 'Info' -Text 'Updating…'
    $ui=$State.Ui; $ui.UpdateAll.IsEnabled=$false; $ui.Act.IsEnabled=$false
    Update-YumUpdatesList -State $State; Update-YumUpdateBusyUi -State $State
    $ui.Details.Text=('Updating {0} program{1}…' -f $Apps.Count,$(if($Apps.Count -eq 1){''}else{'s'}))
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param([string]$Root,[string]$Winget,$List,$P) try{ [void][YumRamBackground]::Enter() }catch{};
        . (Join-Path $Root 'Core\DeviceUpdates.ps1')
        foreach($a in $List){
            $P.Current=[string]$a.Name
            $r=$null; try{ $r=Invoke-YumWingetUpgrade -Winget $Winget -Id ([string]$a.Id) }catch{ $r=Get-YumWingetResult -Code -1 }
            [void]$P.Results.Add($r)
            $P.Done=[int]$P.Done+1
        }
        $P.Finished=$true
    }).AddArgument([string]$script:Yum.Root).AddArgument($w).AddArgument(@($Apps | ForEach-Object { [pscustomobject]@{Name=[string]$_.Data.Name;Id=[string]$_.Data.Id} })).AddArgument($prog)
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
            for($i=0;$i -lt @($c.Rows).Count;$i++){ $c.Final[[string]$c.Rows[$i].Data.Id]=$(if($i -lt @($p.Results).Count){$p.Results[$i]}else{Get-YumWingetResult -Code -1}) }
            # Installers that need administrator rights (per-machine MSI such as OpenOffice): one permission prompt for all.
            $need=@($c.Rows | Where-Object { $r=$c.Final[[string]$_.Data.Id]; -not $r.Ok -and $r.TryAdmin })
            if($need.Count -and -not (Test-YumIsElevated)){
                $st.Progress=$null; $st.BusyStarted=Get-Date
                $st.BusyText=('Windows asks for permission to finish {0} update{1}…' -f $need.Count,$(if($need.Count -eq 1){''}else{'s'}))
                $st.Ui.Details.Text=('{0} need administrator rights: {1}. Windows asks for permission once.' -f $need.Count,(($need | ForEach-Object { $_.Data.Name }) -join ', '))
                foreach($r in $need){ Set-YumUpdateRowState -Row $r -State 'Info' -Text 'Updating as admin…' }
                Update-YumUpdatesList -State $st; Update-YumUpdateBusyUi -State $st
                try{ $c.Admin=Start-YumWingetElevated -Ids @($need | ForEach-Object { [string]$_.Data.Id }) -Winget $c.Winget; $c.AdminRows=$need; $c.Phase='admin'; return }
                catch{ foreach($r in $need){ $x=$c.Final[[string]$r.Data.Id]; $c.Final[[string]$r.Data.Id]=[pscustomobject]@{Code=$x.Code;Hex=$x.Hex;InstallerCode=$x.InstallerCode;Ok=$false;Reboot=$false;TryAdmin=$true;Text='It needs administrator rights and Windows'' permission was not given.'} } }
            }
            $c.Phase='verify'
        }
        if($c.Phase -eq 'admin'){
            if(-not $c.Admin.Proc.HasExited){ Update-YumUpdateBusyUi -State $st; return }
            $res=@(); try{ $res=@(Get-Content -LiteralPath $c.Admin.ResultFile -Raw | ConvertFrom-Json); Remove-Item -LiteralPath $c.Admin.ResultFile -Force -ErrorAction SilentlyContinue }catch{}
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
        $failedIds=@($c.Rows | Where-Object { $x=$c.Final[[string]$_.Data.Id]; $x -and -not $x.Ok } | ForEach-Object { [string]$_.Data.Id })
        Start-YumUpdatesJob -State $st -Argument @{Winget=$c.Winget;Ids=@($c.Rows | ForEach-Object { [string]$_.Data.Id });Failed=$failedIds} -Work {
            param($a)
            $fresh=Get-YumOutdatedApps; $inst=@{}
            foreach($id in @($a.Ids)){ if(@($fresh.Apps | Where-Object { [string]$_.Id -eq $id }).Count -eq 0){ $inst[$id]=Get-YumWingetInstalledVersion -Winget $a.Winget -Id $id } }
            # 5.27.0: for updates that failed, the program's official page (from winget's catalogue) and whether Windows waits for a restart.
            $pages=@{}; foreach($id in @($a.Failed)){ $u=Get-YumWingetHomepage -Winget $a.Winget -Id $id; if($u){ $pages[$id]=$u } }
            $restart=$false; try{ . (Join-Path ([string]$script:Yum.Root) 'Core\HealthCheck.ps1'); $restart=Test-YumRestartPending }catch{}
            [pscustomobject]@{Fresh=$fresh;Installed=$inst;Pages=$pages;Restart=$restart}
        } -Done {
            param($st2,$res)
            $c=$st2.Verify; $st2.Verify=$null; $v=$res | Select-Object -First 1
            $fresh=@(); $inst=@{}; if($v){ $fresh=@($v.Fresh.Apps); $inst=$v.Installed }
            $ok=0; $failed=@(); $reboot=$false; $doneRows=@()
            foreach($r in @($c.Rows)){
                $id=[string]$r.Data.Id; $res1=$c.Final[$id]; $now=$null; if($inst -and $inst.ContainsKey($id)){ $now=$inst[$id] }
                $out=if($v){ Resolve-YumUpdateOutcome -Result $res1 -Id $id -OldVersion ([string]$r.Data.Version) -Fresh $fresh -Installed $now }elseif($res1.Ok){'Updated'}else{'Failed'}
                switch($out){
                    'Updated' { $ok++; if($res1.Reboot){ $reboot=$true }
                        $doneRows+=New-YumUpdateRow -Area 'Program' -Name $r.Data.Name -State 'Good' -StateText 'Updated ' -Text ('{0} -> {1}{2}' -f $r.Data.Version,$(if($now){$now}else{$r.Data.Available}),$(if($res1.Reboot){'  •  restart to finish'}else{''})) -Advice 'winget confirmed the new version is installed.' -Data $r.Data }
                    'NotChanged' { $failed+=$r.Data.Name; $c.Final[$id]=[pscustomobject]@{Ok=$false;Text='The installer ran, but the installed version did not change. This program updates itself: open it and use its own "check for updates", or get the new version from its website.'} }
                    'Removed' { $failed+=$r.Data.Name; $c.Final[$id]=[pscustomobject]@{Ok=$false;Text='The old version was removed but the new one did not install. Install it again from the program''s website (or winget install).'}
                        $doneRows+=New-YumUpdateRow -Area 'Program' -Name $r.Data.Name -State 'Bad' -StateText 'Not installed' -Text 'The update removed the old version and did not finish.' -Advice ([string]$c.Final[$id].Text) -Data $r.Data }
                    default { $failed+=$r.Data.Name }
                }
            }
            # The list: what still waits (with the reason it did not update) + what was confirmed updated.
            $rows=@(New-YumProgramRows -Apps $fresh)
            $pages=@{}; $restart=$false; try{ if($v){ $pages=$v.Pages; $restart=[bool]$v.Restart } }catch{}
            foreach($row in $rows){ $f=$c.Final[[string]$row.Data.Id]; if($f -and -not $f.Ok){
                $why=[string]$f.Text
                # 5.27.0 (user: "OpenOffice update still not downloading"): installer code 1603 after the administrator retry,
                # with files queued for the next Windows start = restart first. And always a way out: the official page.
                $code=0; try{ $code=[int]$f.InstallerCode }catch{}; $hex=''; try{ $hex=[string]$f.Hex }catch{}
                if($restart -and ($code -in 1603,1618,3010 -or $hex -eq '0x8A150006')){ $why='Windows is waiting for a restart (files are queued to be replaced), and this installer will not finish until then. Restart the PC, then press Update again.' }
                $row.State='Bad'; $row.StateText=$(if($restart){'Restart first'}else{'Not updated'}); $row.Text=('{0} -> {1} available  •  last try: {2}' -f $row.Data.Version,$row.Data.Available,$why)
                $page=$null; try{ if($pages -and $pages.ContainsKey([string]$row.Data.Id)){ $page=[string]$pages[[string]$row.Data.Id] } }catch{}
                $row.Advice=($why+$(if($page){' If it still does not update, get the new version from the program''s own website (the button) and install it over the old one - your files and settings stay.'}else{''}))
                if($page -and -not $restart){ $row.Action=('open:'+$page); $row.ActionText='Get it from the website ›' }
            } }
            $st2.Apps=@($rows+$doneRows)
            if(-not $st2.Apps.Count){ $st2.Apps=@(New-YumUpdateRow -Area 'Program' -Name 'Every program is up to date' -State 'Good' -Text 'winget found no newer versions.' -Advice '' -StateText 'Up to date') }
            foreach($r in @($c.Rows)){ [void]$st2.Picked.Remove([string]$r.Key) }
            $st2.Busy=$false; $st2.Progress=$null; $st2.AppsDone=$true; $st2.LastChecked=Get-Date
            $msg=('{0} of {1} updated (checked).' -f $ok,@($c.Rows).Count); if($reboot){ $msg+=' Restart the PC to finish.' }; if($failed.Count){ $msg+=(' Not updated: {0} - click it to see why.' -f ($failed -join ', ')) }
            $st2.Message=$msg; Update-YumUpdatesList -State $st2; Update-YumUpdateBusyUi -State $st2; Update-YumUpdatesExplanation -State $st2; $st2.Ui.Details.Text=$msg
            try{ Show-YumToast -Text ('{0} of {1} programs updated' -f $ok,@($c.Rows).Count) }catch{}
            try{ Write-YumLog ('Program updates: {0}' -f $msg) }catch{}
            # Ticked driver / firmware updates go next (one Windows permission prompt).
            $wu=@($st2['PendingWu'] | Where-Object { $null -ne $_ }); $st2.PendingWu=@(); if($wu.Count){ Start-YumWuInstallRun -State $st2 -Rows $wu }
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

function Invoke-YumPageRevisit {
    # 5.24.0 (user: "update amount changes so dont have to click check again every time"): coming back to a page
    # whose results are old reads them again by itself.
    param([string]$Key)
    if($Key -ne 'Updates'){ return }
    $pg=$script:Yum.Pages['Updates']; if($null -eq $pg -or $null -eq $pg.Window.Tag){ return }
    $st=$pg.Window.Tag
    if([bool]$st['Busy'] -or [int]$st['Jobs'] -gt 0){ return }
    $last=$st['LastChecked']; if($null -eq $last -or ((Get-Date)-[datetime]$last).TotalMinutes -ge 20){ $st.Progress=$null; Start-YumUpdatesLoad -State $st }
}

function Invoke-YumUpdatesBackground {
    # 5.24.0: the Updates badge in the sidebar stays current without opening the page - every 4 hours (first one
    # 3 minutes after start) YUMRAM asks winget and Windows Update, read-only, in the background. An open Updates page
    # re-reads itself every 4 hours too. Never during a game; off with UpdatesAutoCheck=false.
    try{
        if($script:Yum.Config['UpdatesAutoCheck'] -eq $false){ return }
        $bg=$script:Yum['UpdatesBg']
        if($bg -and $bg.Handle){
            if(-not $bg.Handle.IsCompleted){ return }
            $r=$null; try{ $r=@($bg.Ps.EndInvoke($bg.Handle)) | Select-Object -First 1 }catch{}; try{ $bg.Ps.Dispose() }catch{}
            $script:Yum['UpdatesBg']=@{Handle=$null;Ps=$null;Checked=(Get-Date);Count=$(if($r){[int]$r}else{-1})}
            try{ $script:Yum['NavBadgeRefresh']=[datetime]::MinValue; Update-YumNavBadges }catch{}
            return
        }
        if($null -eq $script:Yum['StartedAt']){ $script:Yum['StartedAt']=Get-Date; return }
        if(((Get-Date)-[datetime]$script:Yum['StartedAt']).TotalMinutes -lt 3){ return }
        try{ if($script:Yum.Snapshot -and $script:Yum.Snapshot.Game -and [bool]$script:Yum.Snapshot.Game.Detected){ return } }catch{}
        $pg=$script:Yum.Pages['Updates']
        if($pg -and $pg.Window.Tag){ $st=$pg.Window.Tag; $last=$st['LastChecked']; if(-not [bool]$st['Busy'] -and [int]$st['Jobs'] -eq 0 -and $last -and ((Get-Date)-[datetime]$last).TotalHours -ge 4){ Start-YumUpdatesLoad -State $st }; return }
        if($bg -and $bg.Checked -and ((Get-Date)-[datetime]$bg.Checked).TotalHours -lt 4){ return }
        $ps=[powershell]::Create()
        [void]$ps.AddScript({ param([string]$Root) try{ [void][YumRamBackground]::Enter() }catch{};
            foreach($m in 'Core\Logging.ps1','Core\Config.ps1','Core\Elevation.ps1','Core\Uninstaller.ps1','Core\Security.ps1','Core\DeviceUpdates.ps1'){ . (Join-Path $Root $m) }
            $n=0; try{ $n+=@((Get-YumOutdatedApps).Apps).Count }catch{}
            try{ $o=Get-YumWindowsUpdateOffers; if($o.Available){ $n+=@($o.Items | Where-Object { $_.Kind -in 'Driver','Firmware' }).Count } }catch{}
            $n }).AddArgument([string]$script:Yum.Root)
        $script:Yum['UpdatesBg']=@{Handle=$ps.BeginInvoke();Ps=$ps;Checked=(Get-Date);Count=$(if($bg){[int]$bg.Count}else{-1})}
    }catch{}
}

function Set-YumUpdatesPickAll {
    param([hashtable]$State,[bool]$On)
    foreach($r in @(@($State.Apps)+@($State.Devices) | Where-Object { $null -ne $_ -and [bool]$_.Pickable })){ $r.Selected=$On; if($On){ $State.Picked[[string]$r.Key]=$true }else{ [void]$State.Picked.Remove([string]$r.Key) } }
    Update-YumUpdatesList -State $State
}

function Invoke-YumUpdatesAction {
    param([hashtable]$State)
    $ui=$State.Ui; $r=$ui.Items.SelectedItem; if($null -eq $r){return}
    $a=[string]$r.Action
    try{
        if($a -like 'open:*'){ Start-Process $a.Substring(5); return }
        switch($a){
            'update' {
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Update {0} from {1} to {2}?`n`nwinget downloads the official installer and runs it quietly. The program may close while it updates." -f $r.Data.Name,$r.Data.Version,$r.Data.Available),'YUMRAM - Update program',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumProgramUpdates -State $State -Apps @($r) }
            }
            'wu' {
                $isFw=($r.Area -eq 'Firmware')
                $text=if($isFw){"Install this firmware update?`n`n{0}`n`nPlug in the charger and save your work. Do not turn the PC off while it installs; it will probably restart. Windows asks for administrator permission first." -f $r.Name}else{"Install this driver update?`n`n{0}`n`nWindows asks for administrator permission first; a restart may be needed." -f $r.Name}
                $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,$text,'YUMRAM - Install update',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
                if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumWuInstallRun -State $State -Rows @($r) }
            }
        }
    }catch{ $ui.Details.Text=('Not done: {0}' -f $_.Exception.Message); $State.Busy=$false }
}

function Show-YumUpdates {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Updates.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','Reload','UpdateAll','UpdatePicked','PickAll','AdminPill','AdminText','SumApps','SumDrivers','SumFirmware','SumWindows','ExplainTitle','ExplainText','ExplainAdviceLabel','ExplainAdvice','Act','ActBusy','ActBusyText','ActBusyBar','ActBusyCount','Close','Details'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "Updates page control missing: $n" } }
        $state=@{Window=$window;Ui=$ui;Apps=@();Devices=@();AppsDone=$null;DevicesDone=$null;AppsAvailable=$true;DevicesNote='';Busy=$false;Jobs=0;Progress=$null;Message='';WuJob=$null;BusyText='';BusyStarted=(Get-Date);Picked=@{};PendingWu=@()}
        $window.Tag=$state
        foreach($c in 'Items','Reload','UpdateAll','UpdatePicked','PickAll','Act','Close'){ $ui[$c].Tag=$state }
        if(Test-YumIsElevated){ $ui.AdminPill.Visibility='Collapsed' }else{ $ui.AdminText.Text='Drivers and firmware ask Windows for permission' }
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumUpdatesExplanation -State $s.Tag }catch{} })
        $ui.Act.Add_Click({param($s,$e) try{ Invoke-YumUpdatesAction -State $s.Tag }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ if(-not [bool]$s.Tag.Busy){ $s.Tag.Progress=$null; Start-YumUpdatesLoad -State $s.Tag } }catch{} })
        $ui.Items.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $cb=$e.OriginalSource; if($cb -is [System.Windows.Controls.CheckBox]){ $st=$s.Tag; $k=[string]$cb.Tag
                if([bool]$cb.IsChecked){ $st.Picked[$k]=$true }else{ [void]$st.Picked.Remove($k) }
                foreach($r in @(@($st.Apps)+@($st.Devices))){ if($null -ne $r -and [string]$r.Key -eq $k){ $r.Selected=[bool]$cb.IsChecked } }
                $sel=@(@($st.Apps)+@($st.Devices) | Where-Object { $null -ne $_ -and [bool]$_.Pickable -and [bool]$_.Selected }).Count
                $st.Ui.UpdatePicked.Content=$(if($sel){'Update selected ({0})' -f $sel}else{'Update selected'}); $st.Ui.UpdatePicked.IsEnabled=($sel -gt 0 -and -not [bool]$st.Busy)
                $all=@(@($st.Apps)+@($st.Devices) | Where-Object { $null -ne $_ -and [bool]$_.Pickable }).Count; $st.Ui.PickAll.IsChecked=($all -gt 0 -and $sel -eq $all) } }catch{} })
        $ui.PickAll.Add_Click({param($s,$e) try{ Set-YumUpdatesPickAll -State $s.Tag -On ([bool]$s.IsChecked) }catch{} })
        $ui.UpdatePicked.Add_Click({param($s,$e) try{
            $st=$s.Tag; if($st.Busy){ return }
            $rows=@(@($st.Apps)+@($st.Devices) | Where-Object { $null -ne $_ -and [bool]$_.Pickable -and [bool]$_.Selected })
            if(-not $rows.Count){ return }
            $apps=@($rows | Where-Object { $_.Action -eq 'update' }); $wu=@($rows | Where-Object { $_.Action -eq 'wu' })
            $fw=@($wu | Where-Object { $_.Area -eq 'Firmware' }).Count
            $txt=("Install {0} update{1}?`n`n{2}{3}`n`nPrograms update one after another, quietly (winget); drivers and firmware install together afterwards (Windows asks for permission once).{4}" -f $rows.Count,$(if($rows.Count -eq 1){''}else{'s'}),(($rows | Select-Object -First 14 | ForEach-Object { '• '+$_.Name }) -join "`n"),$(if($rows.Count -gt 14){"`n• …and {0} more" -f ($rows.Count-14)}else{''}),$(if($fw){"`n`nFirmware: plug in the charger and do not turn the PC off; it will probably restart."}else{''}))
            $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,$txt,'YUMRAM - Update selected',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
            if($apps.Count){ $st.PendingWu=$wu; Start-YumProgramUpdates -State $st -Apps $apps } else { Start-YumWuInstallRun -State $st -Rows $wu } }catch{ $s.Tag.Ui.Details.Text=('Not done: {0}' -f $_.Exception.Message) } })
        $ui.UpdateAll.Add_Click({param($s,$e) try{
            $st=$s.Tag; $apps=@($st.Apps | Where-Object { $_.Action -eq 'update' }); if(-not $apps.Count -or $st.Busy){ return }
            $ans=[System.Windows.MessageBox]::Show($script:Yum.Window,("Update {0} programs now?`n`n{1}`n`nOne after another, quietly, with the official installers (winget). Programs may close while they update." -f $apps.Count,(($apps | Select-Object -First 12 | ForEach-Object { '• '+$_.Name }) -join "`n")),'YUMRAM - Update all programs',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -eq [System.Windows.MessageBoxResult]::OK){ Start-YumProgramUpdates -State $st -Apps $apps } }catch{ $s.Tag.Ui.Details.Text=('Not done: {0}' -f $_.Exception.Message) } })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        Start-YumUpdatesLoad -State $state
        if(-not (Enter-YumPage -Key 'Updates' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { Write-YumLogException -Context 'Updates page failed' -Exception $_.Exception; Show-YumMessage -Message ("Updates could not be opened.`n`n{0}" -f $_.Exception.Message) -Title 'YUMRAM - Updates' -Buttons 'OK' -Icon 'Error' }
}
