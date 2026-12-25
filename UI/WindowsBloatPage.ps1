#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.15: Windows bloat page (Core\WindowsBloat.ps1 does the work). Hosted in the main window like the other pages.
# App scans and removals run in a background runspace (Get/Remove-AppxPackage take seconds); the UI thread only
# polls with a DispatcherTimer and renders, as everywhere else in YUMRAM.

function Start-YumBloatWork {
    # Runs $Work (a scriptblock taking one argument) in a runspace with the Windows bloat module loaded,
    # then calls $Done with (State, result) on the UI thread.
    param([hashtable]$State,[scriptblock]$Work,$Argument,[scriptblock]$Done)
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($Shared,[string]$Root,$Arg,[string]$WorkText) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Native.ps1','Core\WindowsBloat.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Shared
        & ([scriptblock]::Create($WorkText)) $Arg
    }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root).AddArgument($Argument).AddArgument($Work.ToString())
    $job=@{Ps=$ps;Handle=$ps.BeginInvoke();State=$State;Done=$Done}
    $t=New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval=[TimeSpan]::FromMilliseconds(250)
    $t.Tag=$job
    $t.Add_Tick({param($s,$e)
        $j=$s.Tag
        if(-not $j.Handle.IsCompleted){return}
        $s.Stop()
        $res=$null
        try{ $res=$j.Ps.EndInvoke($j.Handle) }catch{ try{Write-YumLogException -Context 'Windows bloat background work failed' -Exception $_.Exception}catch{} }
        try{$j.Ps.Dispose()}catch{}
        try{ & $j.Done $j.State $res }catch{ try{Write-YumLogException -Context 'Windows bloat page update failed' -Exception $_.Exception}catch{} }
    })
    $State.Busy=$true
    Update-YumBloatButtons -State $State
    $t.Start()
}

function Update-YumBloatButtons {
    param([hashtable]$State)
    $ui=$State.Ui;$busy=[bool]$State.Busy
    foreach($n in 'Reload','RemoveSuggested','ApplyRecommended'){ $ui[$n].IsEnabled=-not $busy }
    Update-YumBloatExplanation -State $State
}

function Update-YumBloatSummary {
    param([hashtable]$State)
    $ui=$State.Ui
    $ui.SumApps.Text=$(if($State['AppsUnread']){'?'}else{[string]@($State.Apps).Count})   # 5.29.3 (Q-064): not read is not 0
    $ui.SumSuggest.Text=$(if($State['AppsUnread']){'?'}else{[string]@($State.Apps | Where-Object { $_.Suggest -eq 'Remove' }).Count})
    $ui.SumSettings.Text=[string]@($State.Settings | Where-Object { $_.State -ne 'Off' }).Count
    $hist=@(Get-YumBloatHistory)
    $ui.SumRemoved.Text=[string]$hist.Count
    $ui.History.ItemsSource=$null
    $ui.History.ItemsSource=@($hist | Sort-Object Time -Descending | ForEach-Object { [pscustomobject]@{Label=('{0}  •  {1}' -f $_.Name,([string]$_.Time).Replace('T',' ').Substring(0,16));PackageFamilyName=[string]$_.PackageFamilyName} })
}

function Update-YumBloatSettingsList {
    param([hashtable]$State,[string]$KeepKey='')
    $rows=@(Get-YumWindowsBloatTweakRows | ForEach-Object {
        $_ | Add-Member -NotePropertyName SubTitle -NotePropertyValue $(if($_.Scope -eq 'Machine'){'whole PC • needs administrator'}else{'your account'}) -Force; $_ })
    # 5.24.0: services that start with Windows for hardware / features this PC does not have (found by the scan).
    $idle=@($State['IdleTweaks'] | Where-Object { $null -ne $_ })
    if($idle.Count){ $rows=@($rows+@(Get-YumWindowsBloatTweakRows -Tweaks $idle | ForEach-Object { $_ | Add-Member -NotePropertyName SubTitle -NotePropertyValue 'service • needs administrator' -Force; $_ })) }
    $State.Settings=$rows
    $State.Ui.Settings.ItemsSource=$null
    $State.Ui.Settings.ItemsSource=$rows
    if($KeepKey){ foreach($r in $rows){ if($r.Key -eq $KeepKey){ $State.Ui.Settings.SelectedItem=$r; break } } }
    Update-YumBloatSummary -State $State
}

function Set-YumBloatAppRows {
    param([hashtable]$State,$Rows,[string]$KeepKey='')
    $apps=@($Rows | Where-Object { $null -ne $_ } | ForEach-Object {
        $sub=@($_.Publisher)
        if([bool]$_.Provisioned){$sub+='also set up for new users'}
        $_ | Add-Member -NotePropertyName SubTitle -NotePropertyValue (($sub | Where-Object {$_}) -join '  •  ') -Force; $_ })
    $State.Apps=$apps
    $State.Ui.Apps.ItemsSource=$null
    $State.Ui.Apps.ItemsSource=$apps
    if($KeepKey){ foreach($a in $apps){ if($a.Key -eq $KeepKey){ $State.Ui.Apps.SelectedItem=$a; break } } }
    Update-YumBloatSummary -State $State
}

function Start-YumBloatScan {
    param([hashtable]$State,[string]$KeepKey='',[string]$Message='')
    $State.Ui.Details.Text='Reading the app list from Windows…'
    $State.KeepKey=$KeepKey;$State.AfterMessage=$Message
    Start-YumBloatWork -State $State -Work { param($a) $l=Get-YumWindowsBloatList; [pscustomobject]@{Read=[bool]$l.Read;Apps=@($l.Apps);Idle=@(Get-YumIdleServiceTweaks)} } -Argument $null -Done {
        param($st,$res)
        $st.Busy=$false
        $r=@($res) | Select-Object -Last 1
        $st.IdleTweaks=if($r -and $null -ne $r.PSObject.Properties['Idle']){ @($r.Idle) }else{ @() }
        # 5.29.3 (Q-064): no answer, or no app list from Windows, is said - never "0 apps".
        $st['AppsUnread']=(-not $r -or $null -eq $r.PSObject.Properties['Read'] -or -not [bool]$r.Read)
        Set-YumBloatAppRows -State $st -Rows $(if($r -and $null -ne $r.PSObject.Properties['Apps']){ @($r.Apps) }else{ @() }) -KeepKey ([string]$st.KeepKey)
        Update-YumBloatSettingsList -State $st
        $st.Ui.Details.Text=if($st.AfterMessage){[string]$st.AfterMessage}elseif($st['AppsUnread']){'Windows gave YUMRAM no list of installed apps, so it can''t say which preinstalled ones are here. Press Check again.'}else{('{0} preinstalled apps from YUMRAM''s list are on this PC  •  {1} ad and tip settings checked  •  {2:T}' -f @($st.Apps).Count,@($st.Settings).Count,(Get-Date))}
        Update-YumBloatButtons -State $st
    }
}

function Update-YumBloatServices {
    # 5.29.3 (Q-148): reads only the services again, in the background. Without it a service kept its old row after Undo: "Press Undo",
    # and the button that changes it once more, on a Windows that doesn't start it by itself.
    param([hashtable]$State,[string]$KeepKey='')
    $State.KeepKey=$KeepKey
    Start-YumBloatWork -State $State -Work { param($a) [pscustomobject]@{Idle=@(Get-YumIdleServiceTweaks)} } -Argument $null -Done {
        param($st,$res)
        $st.Busy=$false
        $r=@($res) | Select-Object -Last 1
        if($r -and $null -ne $r.PSObject.Properties['Idle']){ $st.IdleTweaks=@($r.Idle) }   # no answer: the rows stay as they are
        Update-YumBloatSettingsList -State $st -KeepKey ([string]$st.KeepKey)
        Update-YumBloatButtons -State $st
    }
}

function Invoke-YumBloatSetting {
    # The buttons "Turn it off" / "Start only when needed" and "Undo" for the setting that is selected.
    param([hashtable]$State,$Item,[switch]$Undo)
    $r=Set-YumBloatTweak -Tweak $Item.Tweak -Undo:$Undo
    $State.Ui.Details.Text=[string]$r.Reason
    try{ Show-YumToast -Kind $(if($r.Success){'Ok'}else{'Warn'}) -Text ([string]$r.Reason) }catch{}
    $id=[string]$Item.Tweak.Id
    if($Undo -and $r.Success){ $State.IdleTweaks=@($State['IdleTweaks'] | Where-Object { $null -ne $_ -and -not ([string]$_.Id -eq $id -and [bool]$_['Stuck']) }) }   # undone: "Press Undo" is over at once
    Update-YumBloatSettingsList -State $State -KeepKey ([string]$Item.Key)
    if($id -like 'Svc*'){ Update-YumBloatServices -State $State -KeepKey ([string]$Item.Key) }
}

function Get-YumBloatSelection {
    param([hashtable]$State)
    if($State.Focus -eq 'Settings'){ return $State.Ui.Settings.SelectedItem }
    return $State.Ui.Apps.SelectedItem
}

function Update-YumBloatExplanation {
    param([hashtable]$State)
    $ui=$State.Ui;$it=Get-YumBloatSelection -State $State
    $ui.GetBack.IsEnabled=($null -ne $ui.History.SelectedItem -and [string]$ui.History.SelectedItem.PackageFamilyName)
    if($null -eq $it){ $ui.ExplainTitle.Text='Click an app or a setting';$ui.ExplainSub.Text='';$ui.ExplainBody.Visibility='Collapsed';return }
    $ui.ExplainBody.Visibility='Visible'
    $ui.ExplainTitle.Text=[string]$it.Name
    $ui.ExplainWhy.Text=[string]$it.Why
    $admin=Test-YumIsElevated
    if($it.Kind -eq 'App'){
        $ui.ExplainSub.Text=('{0}  •  version {1}  •  advice: Your call' -f $it.Publisher,$it.Version)   # 5.29.3 (Q-147): YUMRAM can't know whether someone uses an app
        # 5.29.3 (Q-058): "Your files are not touched" was not true for what an app keeps in its own folder.
        $kept=$(if([long]$it.DataBytes -ge 1MB){' ({0} on this PC)' -f (Format-YumBytes ([long]$it.DataBytes))}else{''})
        $ui.ExplainEffect.Text=('The app is uninstalled for your account. Windows also deletes everything the app saved inside itself{0}{1}. Files in your own folders, such as Documents and Pictures, stay.' -f $kept,$(if([string]$it.Own){': '+[string]$it.Own}else{', such as its settings'}))
        $ui.ExplainUndo.Text='The app: yes, "Get it back" under "Removed by YUMRAM" opens its Microsoft Store page if it is still offered there. What was saved inside the app: no.'
        $ui.ForNewUsers.Visibility=if([bool]$it.Provisioned){'Visible'}else{'Collapsed'}
        $ui.ForNewUsers.IsEnabled=$admin
        $ui.Act.Content='Remove this app';$ui.Act.Visibility='Visible';$ui.Undo.Visibility='Collapsed'
        $ui.Act.IsEnabled=-not [bool]$State.Busy
    } else {
        $ui.ExplainSub.Text=('{0}  •  now: {1}  •  advice: {2}' -f $(if($it.Scope -eq 'Machine'){'Whole PC (administrator)'}else{'Your account'}),$it.State,$it.Suggest)
        $ui.ExplainEffect.Text=('{0} Takes effect: {1}.' -f $(if($it.State -eq 'Off'){'It is already off.'}else{'Windows stops showing it.'}),$it.When)
        $ui.ExplainUndo.Text=if($it.Undoable){'Yes. YUMRAM saved the original values when it turned this off; Undo puts them back exactly.'}else{'Yes. YUMRAM saves the original values before changing anything, so Undo puts them back exactly.'}
        $ui.ForNewUsers.Visibility='Collapsed'
        $ui.Act.Content='Turn it off';$ui.Act.Visibility=if($it.State -eq 'Off'){'Collapsed'}else{'Visible'}
        # 5.24.0: a service for hardware this PC lacks - it is set to start only when needed, not turned off.
        if([string]$it.Tweak.Id -like 'Svc*'){
            $stuck=[bool]$it.Tweak['Stuck']   # 5.29.3 (Q-148): changed by an older version, and this Windows has no rule for starting it
            $ui.ExplainSub.Text=('Windows service  •  now: {0}  •  advice: {1}' -f $(if($stuck){'set to start only when needed'}elseif($it.State -eq 'Off'){'starts only when needed'}else{'starts with Windows'}),$it.Suggest)
            $ui.ExplainEffect.Text=('{0} Takes effect: {1}.' -f $(if($it.State -eq 'Off'){'It already starts only when needed. Windows has its own rule for that.'}else{'It no longer starts together with Windows. It stays on this PC, and Windows has its own rule for starting it when it''s needed.'}),$it.When)
            if($stuck){ $ui.ExplainEffect.Text='Press "Undo", then restart the PC.' }
            $ui.Act.Content='Start only when needed'
        }
        $ui.Undo.Visibility=if($it.Undoable){'Visible'}else{'Collapsed'}
        $needAdmin=($it.Scope -eq 'Machine' -and -not $admin)
        $ui.Act.IsEnabled=(-not $needAdmin -and -not [bool]$State.Busy -and -not ([string]$it.Tweak.Id -like 'Svc*' -and -not (Test-YumServiceStartsItself -Service (([string]$it.Tweak.Id).Substring(3)))))
        $ui.Undo.IsEnabled=-not $needAdmin -and -not [bool]$State.Busy
        $ui.Act.ToolTip=if($needAdmin){'This is a Windows policy for the whole PC; run YUMRAM as administrator to change it.'}else{$null}
    }
}

function Confirm-YumBloat {
    param([string]$Message,[string]$Title='YUMRAM - Windows bloat')
    $r=[System.Windows.MessageBox]::Show($script:Yum.Window,$Message,$Title,[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
    return ($r -eq [System.Windows.MessageBoxResult]::Yes)
}

function Invoke-YumBloatRemoveApps {
    param([hashtable]$State,[object[]]$Apps,[bool]$ForNewUsers)
    $list=@($Apps | ForEach-Object { [pscustomobject]@{Name=$_.Name;PackageName=$_.PackageName;PackageFullName=$_.PackageFullName;PackageFamilyName=$_.PackageFamilyName;Version=$_.Version;ProvisionedName=$_.ProvisionedName} })
    $State.Ui.Details.Text=('Removing {0} app{1}…' -f $list.Count,$(if($list.Count -eq 1){''}else{'s'}))
    Start-YumBloatWork -State $State -Argument @{Apps=$list;ForNewUsers=$ForNewUsers} -Work {
        param($a)
        foreach($app in @($a.Apps)){ Remove-YumWindowsBloatApp -App $app -ForNewUsers:([bool]$a.ForNewUsers) }
    } -Done {
        param($st,$res)
        $st.Busy=$false
        $ok=@($res | Where-Object { $_.Success }).Count;$bad=@($res | Where-Object { -not $_.Success })
        $msg=if(@($res).Count -eq 1){[string]@($res)[0].Reason}else{('{0} removed{1}. To install one again, use "Removed by YUMRAM".' -f $ok,$(if($bad.Count){(', {0} could not be removed: {1}' -f $bad.Count,(($bad | ForEach-Object {$_.Reason}) -join '; '))}else{''}))}
        try{ Show-YumToast -Kind $(if($bad.Count){'Warn'}else{'Ok'}) -Text $msg }catch{}
        Start-YumBloatScan -State $st -Message $msg
    }
}

function Show-YumWindowsBloat {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\WindowsBloat.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Apps','Settings','Reload','AdminPill','AdminText','SumApps','SumSuggest','SumSettings','SumRemoved','ExplainTitle','ExplainSub','ExplainWhy','ExplainBody','ExplainEffect','ExplainUndo','ForNewUsers','Act','Undo','History','GetBack','RemoveSuggested','ApplyRecommended','Close','Details'){$ui[$n]=$window.FindName($n);if($null -eq $ui[$n]){throw "Windows bloat page control missing: $n"}}
        $state=@{Window=$window;Ui=$ui;Apps=@();Settings=@();Focus='Apps';Busy=$false}
        $window.Tag=$state
        foreach($c in 'Apps','Settings','Reload','Act','Undo','History','GetBack','RemoveSuggested','ApplyRecommended','Close'){$ui[$c].Tag=$state}
        if(Test-YumIsElevated){$ui.AdminPill.Visibility='Collapsed'}else{$ui.AdminText.Text='Not administrator: whole-PC settings and "new users" are read-only'}
        $ui.Apps.Add_SelectionChanged({param($s,$e)try{ if($null -ne $s.SelectedItem){$s.Tag.Focus='Apps';$s.Tag.Ui.Settings.SelectedItem=$null}; Update-YumBloatExplanation -State $s.Tag }catch{}})
        $ui.Settings.Add_SelectionChanged({param($s,$e)try{ if($null -ne $s.SelectedItem){$s.Tag.Focus='Settings';$s.Tag.Ui.Apps.SelectedItem=$null}; Update-YumBloatExplanation -State $s.Tag }catch{}})
        $ui.History.Add_SelectionChanged({param($s,$e)try{ Update-YumBloatExplanation -State $s.Tag }catch{}})
        $ui.Reload.Add_Click({param($s,$e)try{ $sel=Get-YumBloatSelection -State $s.Tag; Start-YumBloatScan -State $s.Tag -KeepKey $(if($sel){[string]$sel.Key}else{''}) }catch{Write-YumLogException -Context 'Windows bloat reload failed' -Exception $_.Exception}})
        $ui.Act.Add_Click({param($s,$e)
            $st=$s.Tag;$it=Get-YumBloatSelection -State $st;if($null -eq $it -or $st.Busy){return}
            if($it.Kind -eq 'App'){
                if(-not (Confirm-YumBloat -Message ('Remove {0}?{1}{1}It is uninstalled for your account. You can install it again from the Microsoft Store, if it is still offered there.{2}' -f $it.Name,[Environment]::NewLine,$(if([string]$it.Own){[Environment]::NewLine+[Environment]::NewLine+(Get-YumBloatOwnText -Apps @($it))}else{' Its own settings are deleted with it.'})))){return}
                Invoke-YumBloatRemoveApps -State $st -Apps @($it) -ForNewUsers ([bool]$st.Ui.ForNewUsers.IsChecked)
            } else {
                Invoke-YumBloatSetting -State $st -Item $it
            }
        })
        $ui.Undo.Add_Click({param($s,$e)
            $st=$s.Tag;$it=Get-YumBloatSelection -State $st;if($null -eq $it -or $it.Kind -ne 'Setting' -or $st.Busy){return}
            Invoke-YumBloatSetting -State $st -Item $it -Undo
        })
        $ui.RemoveSuggested.Add_Click({param($s,$e)
            $st=$s.Tag;if($st.Busy){return}
            $pick=Select-YumBloatBulkApps -Apps @($st.Apps); $sel=@($pick.Apps); $leftText=Get-YumBloatLeftText -Left @($pick.Left)   # 5.29.3 (Q-058): looked at again now
            if($leftText){ $st.Ui.Details.Text=$leftText; try{ $st.Ui.Apps.Items.Refresh() }catch{}; try{ Write-YumLog ('Windows bloat: {0} app(s) left the offer at the click (saved something since the page was loaded, or not readable).' -f @($pick.Left).Count) }catch{}; if($sel.Count -eq 0){ return } }
            if($sel.Count -eq 0){ $none='None of the apps that can be removed together is installed.'; $st.Ui.Details.Text=$none; try{Show-YumToast -Text $none}catch{}; return }
            $names=($sel | ForEach-Object { '  •  '+$_.Name }) -join [Environment]::NewLine
            if(-not (Confirm-YumBloat -Message ('Remove these {0} apps?{1}{1}{2}{1}{1}Please only go on if you don''t use any of them. They are uninstalled for your account. Anything saved inside them is deleted too, such as game progress or settings. You can install them again from the Microsoft Store if it still offers them, but without what was saved in them.' -f $sel.Count,[Environment]::NewLine,$names))){return}
            Invoke-YumBloatRemoveApps -State $st -Apps $sel -ForNewUsers $false   # review fix: bulk removal is for your account only (new-user removal is per app, by checkbox)
        })
        $ui.ApplyRecommended.Add_Click({param($s,$e)
            $st=$s.Tag
            $sel=@($st.Settings | Where-Object { $_.Suggest -eq 'Recommended' -and $_.State -ne 'Off' -and ($_.Scope -ne 'Machine' -or (Test-YumIsElevated)) })
            if($sel.Count -eq 0){ $st.Ui.Details.Text='Every recommended setting is already off.'; try{Show-YumToast -Text 'Every recommended setting is already off.'}catch{}; return }
            $names=($sel | ForEach-Object { '  •  '+$_.Name }) -join [Environment]::NewLine
            if(-not (Confirm-YumBloat -Message ('Turn off these {0}?{1}{1}{2}{1}{1}YUMRAM saves the original values first, so each one can be undone exactly.' -f $sel.Count,[Environment]::NewLine,$names))){return}
            $ok=0;$bad=@()
            foreach($it in $sel){ $r=Set-YumBloatTweak -Tweak $it.Tweak; if($r.Success){$ok++}else{$bad+=$r.Reason} }
            $msg=('{0} setting{1} turned off.{2} Some take effect after you sign out and back in.' -f $ok,$(if($ok -eq 1){''}else{'s'}),$(if($bad.Count){' Failed: '+($bad -join '; ')}else{''}))
            $st.Ui.Details.Text=$msg
            try{ Show-YumToast -Kind $(if($bad.Count){'Warn'}else{'Ok'}) -Text $msg }catch{}
            Update-YumBloatSettingsList -State $st
        })
        $ui.GetBack.Add_Click({param($s,$e)try{ $h=$s.Tag.Ui.History.SelectedItem; if($null -ne $h){ Open-YumBloatStorePage -PackageFamilyName ([string]$h.PackageFamilyName) } }catch{Write-YumLogException -Context 'Open Store page failed' -Exception $_.Exception}})
        $ui.Close.Add_Click({param($s,$e)$s.Tag.Window.Close()})
        Update-YumBloatSettingsList -State $state
        Start-YumBloatScan -State $state
        if(-not (Enter-YumPage -Key 'WindowsBloat' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Windows bloat' -ErrorInfo $_ -Context 'Windows bloat page failed' -OnRetry { Show-YumWindowsBloat }) }   # 5.28.9 (TODO 174)
}
