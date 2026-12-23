#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.7: Startup apps page (Core\Startup.ps1 does the work). Hosted in the main window like the other pages.

function ConvertTo-YumStartupRow {
    param($App,$Impact=$null)
    $sub=@($App.Publisher)
    if($App.Scope -eq 'All users'){$sub+='all users'}
    if($App.ApprovedKey -eq 'StoreTask'){$sub+='Store app'}elseif($App.ApprovedKey -eq 'ScheduledTask'){$sub+='runs when you sign in (task)'}
    if(-not $App.Enabled -and $null -ne $App.DisabledAt){$sub+=('off since {0:d MMM yyyy}' -f $App.DisabledAt)}
    $mem=if($App.Running){if([double]$App.MemoryMB -ge 1024){'{0:N1} GB' -f ([double]$App.MemoryMB/1024)}else{'{0:N0} MB' -f [double]$App.MemoryMB}}else{'—'}
    # 5.27.0: an app YUMRAM opens a minute after sign-in is off in Windows' list, but it still starts - say so.
    $late=$false; try{ $late=Test-YumAppDelayed $App }catch{}
    if($late){ $sub+=$(if($script:Yum.Config['StartWithWindows'] -eq $false){'Start later needs YUMRAM to start with Windows - press Start normally'}else{'YUMRAM opens it 1 minute after sign-in'}) }   # 5.28.4 (#25)
    $App | Add-Member -NotePropertyName Delayed -NotePropertyValue $late -Force
    $App | Add-Member -NotePropertyName StateText -NotePropertyValue $(if($late){'Later'}elseif($App.Enabled){'On'}else{'Off'}) -Force
    $App | Add-Member -NotePropertyName SubTitle -NotePropertyValue ($sub -join '  •  ') -Force
    $App | Add-Member -NotePropertyName MemoryText -NotePropertyValue $mem -Force
    # 5.28.4: what it costs at sign-in (Core\StartupDelay.ps1, measured about 90 s after sign-in).
    $im=$null; try{ $im=Get-YumStartupImpactFor -Map $Impact -ExePath ([string]$App.ExePath) }catch{}
    $App | Add-Member -NotePropertyName ImpactLevel -NotePropertyValue $(if($im){[string]$im.Level}else{''}) -Force
    $App | Add-Member -NotePropertyName ImpactText -NotePropertyValue $(if($im){[string]$im.Level}elseif($null -eq $Impact){'Not measured'}else{'—'}) -Force
    $App | Add-Member -NotePropertyName ImpactTip -NotePropertyValue $(if($im){'{0:N1} s of processor time and {1:N1} MB read and written in the first 90 seconds after sign-in (average of {2} of the last {3} sign-ins).' -f ([double]$im.CpuMs/1000),[double]$im.IoMB,[int]$im.Seen,[int]$im.Of}elseif($null -eq $Impact){'Measured about 90 seconds after you sign in, when YUMRAM starts with Windows. Restart your PC to see it.'}else{'Did not run in the first 90 seconds of the last sign-ins.'}) -Force
    # 5.15.2: say plainly what to do (user report: hard to tell recommended / your call / keep).
    # 5.29.3 (Q-145): the names of programs decide much of it, so no answer recommends turning one off.
    $label=switch([string]$App.Suggestion){'Keep'{'Keep on (required)'};'Careful'{'Careful'};default{'Your call'}}
    $App | Add-Member -NotePropertyName AdviceLabel -NotePropertyValue $label -Force
    return $App
}

function Update-YumStartupList {
    param([hashtable]$State,[string]$KeepName='')
    $ui=$State.Ui
    # 5.15: Run keys + Startup folders at once; Store apps and sign-in tasks come from a background read.
    $no=New-Object Collections.Generic.List[string]   # 5.29.3 (D-041): what Windows did not let YUMRAM read is said, not left out
    $all=@(Get-YumStartupApps -SkipExtras -Unread $no)+@($State['Extras'] | Where-Object { $null -ne $_ })
    foreach($x in @($State['ExtrasUnread'])){ if($x){ $no.Add([string]$x) } }
    $impactMap=$null; try{ $impactMap=Get-YumStartupImpactMap }catch{}
    $apps=@($all | Sort-Object @{Expression={[int](-not $_.Enabled)}},@{Expression={-[double]$_.MemoryMB}},Friendly | ForEach-Object { ConvertTo-YumStartupRow -App $_ -Impact $impactMap })
    $State.Apps=$apps
    $ui.Items.ItemsSource=$null
    $ui.Items.ItemsSource=$apps
    $on=@($apps|Where-Object{$_.Enabled})
    $ui.SumOn.Text=[string]$on.Count
    $ui.SumOff.Text=[string]@($apps|Where-Object{-not $_.Enabled}).Count
    $ramMB=Get-YumSum -Items $on -Property MemoryMB
    $ui.SumRam.Text=if($ramMB -ge 1024){'{0:N1} GB' -f ($ramMB/1024)}else{'{0:N0} MB' -f $ramMB}
    $ui.SumSuggest.Text=[string]@($on|Where-Object{$_.AdviceLabel -eq 'Your call'}).Count
    $ready=$null; try{ $ready=Get-YumReadySummary }catch{}
    $ui.Details.Text=('{0} startup apps found • same list and on/off switch as Task Manager{2} • checked {1:T}' -f $apps.Count,(Get-Date),$(if($ready -and $ready.Text){' • '+$ready.Text}else{''}))
    if($no.Count){ $ui.Details.Text=('Not checked: {0}. Press Check again. • {1}' -f ((@($no) | Select-Object -Unique) -join ', '),[string]$ui.Details.Text) }
    if($KeepName){ foreach($a in $apps){ if(('{0}|{1}|{2}' -f $a.HiveName,$a.ApprovedKey,$a.Name) -eq $KeepName){ $ui.Items.SelectedItem=$a; break } } }
    Update-YumStartupExplanation -State $State
}

function Start-YumStartupExtras {
    # Reads Store app startup tasks and sign-in scheduled tasks off the UI thread, then merges them in.
    param([hashtable]$State,[string]$KeepName='')
    if($null -ne $State['ExtrasPs']){return}
    $ps=[powershell]::Create()
    [void]$ps.AddScript({
        param($Shared,[string]$Root) try{ [void][YumRamBackground]::Enter() }catch{};
        foreach($m in 'Core\Logging.ps1','Core\Native.ps1','Core\Startup.ps1'){ . (Join-Path $Root $m) }
        $script:Yum=$Shared
        $byPath=@{}
        foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){ $path='';try{$path=[string][YumRamProcActivity]::ImagePath($p.Id)}catch{}; if([string]::IsNullOrWhiteSpace($path)){continue}; $k=$path.ToLowerInvariant(); if(-not $byPath.ContainsKey($k)){$byPath[$k]=[pscustomobject]@{Bytes=[int64]0;Count=0}}; $byPath[$k].Bytes+=[int64]$p.WorkingSet64;$byPath[$k].Count++ }
        $no=New-Object Collections.Generic.List[string]; $a=@(); $b=@()
        try{ $a=@(Get-YumStoreStartupTasks -ByPath $byPath) }catch{ $no.Add('Store apps') }
        try{ $b=@(Get-YumSignInTasks -ByPath $byPath -Unread $no) }catch{ $no.Add('scheduled tasks') }
        [pscustomobject]@{Rows=@($a+$b);Unread=@($no)}
    }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root)
    $State['ExtrasPs']=$ps;$State['ExtrasHandle']=$ps.BeginInvoke();$State['ExtrasKeep']=$KeepName
    $State.Ui.Details.Text='Also checking Store apps and tasks that run when you sign in…'
    $t=New-Object System.Windows.Threading.DispatcherTimer;$t.Interval=[TimeSpan]::FromMilliseconds(300);$t.Tag=$State
    $t.Add_Tick({param($s,$e)
        $st=$s.Tag; if(-not $st['ExtrasHandle'].IsCompleted -or (Test-YumNameProofBusy)){return}   # 5.29.3 (Q-113): the list below shows who signed what
        $s.Stop()
        try{ $x=@($st['ExtrasPs'].EndInvoke($st['ExtrasHandle']))[-1]; $st['Extras']=@($x.Rows); $st['ExtrasUnread']=@($x.Unread) }catch{ $st['Extras']=@(); $st['ExtrasUnread']=@('Store apps and tasks that run when you sign in'); try{Write-YumLogException -Context 'Startup extras failed' -Exception $_.Exception}catch{} }
        try{$st['ExtrasPs'].Dispose()}catch{}; $st['ExtrasPs']=$null
        try{ Update-YumStartupList -State $st -KeepName ([string]$st['ExtrasKeep']) }catch{}
    })
    $t.Start()
}

function Update-YumStartupExplanation {
    param([hashtable]$State)
    $ui=$State.Ui;$a=$ui.Items.SelectedItem
    if($null -eq $a){ $ui.ExplainTitle.Text='Click a program';$ui.ExplainSub.Text='';$ui.ExplainAdvice.Text='Pick a program to see what it is, what it is for, how much RAM it uses right now, and what happens if it no longer starts with Windows.';$ui.ExplainBody.Visibility='Collapsed';return }   # 5.15.2: no leftover text from the last selection
    $ui.ExplainBody.Visibility='Visible'
    $ui.ExplainTitle.Text=[string]$a.Friendly
    $ui.ExplainSub.Text=('{0}  •  {1}' -f $a.Publisher,$(if($a.Enabled){'starts with Windows'}else{'does not start with Windows'}))
    $ui.ExplainAdvice.Text=[string]$a.Advice
    # 5.15.2: what it is for (which device / feature), so the advice makes sense.
    try{ $pp=Get-YumPurpose -Name ([string]$a.Name) -Path ([string]$a.ExePath) -Publisher ([string]$a.Publisher) -DisplayName ([string]$a.Friendly) -PartOfWindows:([string]$a.Kind -eq 'Windows' -or (Get-YumPartPlace -Path ([string]$a.ExePath)).Place -eq 'Windows'); if($pp.Text){ $ui.ExplainAdvice.Text=('{0}{1}{1}{2}' -f $pp.Text,[Environment]::NewLine,[string]$a.Advice) } }catch{}
    $ui.ExplainNow.Text=if($a.Running){('Running and using {0} of RAM ({1} process{2}).' -f $a.MemoryText,$a.ProcessCount,$(if([int]$a.ProcessCount -eq 1){''}else{'es'}))}else{'Not running right now, so it is not using any RAM.'}
    if([string]$a.ImpactLevel){ $ui.ExplainNow.Text+=(' Startup impact: {0} - {1}' -f $a.ImpactLevel,[string]$a.ImpactTip) }
    $ui.ExplainEffect.Text=if($a.Enabled){Get-YumStartupEffectText -App $a}else{'It is already off. Turning it back on makes it start by itself next time you sign in.'}
    $ui.ExplainPath.Text=if($a.ExePath){[string]$a.ExePath}else{[string]$a.Command}
    $ui.OpenLocation.IsEnabled=($a.FileExists -eq $true)
    if($a.Enabled){
        $task=([string]$a.ApprovedKey -eq 'ScheduledTask')   # 5.29.3 (Q-072): the button says what it does
        $ui.Toggle.Content=$(if($task){'Turn the whole task off'}else{'Turn off at startup'})
        $ui.Toggle.IsEnabled=-not [bool]$a.Locked
        $ui.Toggle.ToolTip=if($a.Locked){'YUMRAM keeps security and anti-cheat software starting with Windows.'}elseif($task){'Switches the task off in Windows'' Task Scheduler. Nothing is deleted.'}else{'Uses the same switch as Task Manager. Nothing is deleted.'}
    } else {
        $ui.Toggle.Content='Turn back on'
        $ui.Toggle.IsEnabled=$true
        $ui.Toggle.ToolTip='Start this program with Windows again.'
    }
    # 5.27.0: start later (YUMRAM opens it a minute after sign-in) / start normally again.
    $late=$false; try{ $late=[bool]$a.Delayed }catch{}
    if($late){
        $ui.ExplainSub.Text=('{0}  •  YUMRAM opens it about a minute after you sign in' -f $a.Publisher)
        $ui.ExplainEffect.Text='Windows no longer starts it during sign-in (that keeps the start quick); YUMRAM opens it a minute later, once the desktop is ready. "Start normally" puts it back exactly as it was.'
        $ui.StartLater.Content='Start normally (with Windows)'; $ui.StartLater.Visibility='Visible'; $ui.StartLater.IsEnabled=$true
        $ui.Toggle.Content='Turn off at startup'; $ui.Toggle.IsEnabled=$false; $ui.Toggle.ToolTip='First press "Start normally", then turn it off if you do not want it at all.'
    } else {
        $can=$false; try{ $can=([bool]$a.Enabled -and (Test-YumCanDelay $a)) }catch{}
        $ui.StartLater.Content='Start 1 minute after sign-in'; $ui.StartLater.Visibility=$(if($can){'Visible'}else{'Collapsed'}); $ui.StartLater.IsEnabled=$can
    }
    if([bool]$a.NeedsAdmin -and -not (Test-YumIsElevated)){$ui.Toggle.IsEnabled=$false;$ui.Toggle.ToolTip='This one starts for all users; run YUMRAM as administrator to change it.'}
}

function Show-YumStartupApps {
    try {
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\Startup.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}
        foreach($n in 'Items','Inventory','RightClick','Reload','AdminPill','AdminText','SumOn','SumOff','SumRam','SumSuggest','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainNow','ExplainEffect','ExplainPath','Toggle','StartLater','OpenLocation','Close','Details'){$ui[$n]=$window.FindName($n);if($null -eq $ui[$n]){throw "Startup page control missing: $n"}}
        $state=@{Window=$window;Ui=$ui;Apps=@()}
        $window.Tag=$state
        foreach($c in 'Items','Reload','Toggle','StartLater','OpenLocation','Close'){$ui[$c].Tag=$state}
        $ui.StartLater.Add_Click({param($s,$e) try{ $st=$s.Tag;$a=$st.Ui.Items.SelectedItem;if($null -eq $a){return}; $r=Set-YumStartupDelay -App $a -On (-not [bool]$a.Delayed); $st.Ui.Details.Text=[string]$r.Reason; try{ Show-YumToast -Text ([string]$r.Reason) }catch{}; if($r.Success){ Update-YumStartupList -State $st -KeepName (Get-YumStartupAppKey $a); $st.Ui.Details.Text=[string]$r.Reason } }catch{ $s.Tag.Ui.Details.Text=$_.Exception.Message } })   # 5.27.0
        if(Test-YumIsElevated){$ui.AdminPill.Visibility='Collapsed'}else{$ui.AdminText.Text='Not administrator: "all users" apps are read-only'}
        $ui.Items.Add_SelectionChanged({param($s,$e)try{Update-YumStartupExplanation -State $s.Tag}catch{}})
        $ui.Inventory.Add_Click({ try{ Show-YumStartupInventory }catch{ Write-YumLogException -Context 'Startup inventory failed' -Exception $_.Exception } })
        $ui.RightClick.Add_Click({ try{ Show-YumContextMenuCleaner }catch{ Write-YumLogException -Context 'Right-click menu failed' -Exception $_.Exception } })   # 5.28.4
        $ui.Reload.Add_Click({param($s,$e)try{$sel=$s.Tag.Ui.Items.SelectedItem;$k=if($sel){'{0}|{1}|{2}' -f $sel.HiveName,$sel.ApprovedKey,$sel.Name}else{''};Update-YumStartupList -State $s.Tag -KeepName $k;Start-YumStartupExtras -State $s.Tag -KeepName $k}catch{Write-YumLogException -Context 'Startup list reload failed' -Exception $_.Exception}})
        $ui.Toggle.Add_Click({param($s,$e)
            $st=$s.Tag;$a=$st.Ui.Items.SelectedItem;if($null -eq $a){return}
            $r=Set-YumStartupAppEnabled -App $a -Enabled (-not [bool]$a.Enabled)
            $st.Ui.Details.Text=[string]$r.Reason
            if($r.Success -and [string]$a.ApprovedKey -in @('StoreTask','ScheduledTask')){ $a.Enabled=(-not [bool]$a.Enabled) }   # cached background row: reflect the change now
            if($r.Success){try{Update-YumStartupList -State $st -KeepName ('{0}|{1}|{2}' -f $a.HiveName,$a.ApprovedKey,$a.Name);$st.Ui.Details.Text=[string]$r.Reason}catch{}}
        })
        $ui.OpenLocation.Add_Click({param($s,$e)try{$a=$s.Tag.Ui.Items.SelectedItem;if($null -ne $a -and $a.FileExists){Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"{0}"' -f $a.ExePath)}}catch{Write-YumLogException -Context 'Open startup app location failed' -Exception $_.Exception}})
        $ui.Close.Add_Click({param($s,$e)$s.Tag.Window.Close()})
        Update-YumStartupList -State $state
        Start-YumStartupExtras -State $state
        if(-not (Enter-YumPage -Key 'Startup' -Window $window -Persistent)){
            $window.Owner=$script:Yum.Window
            [void]$window.ShowDialog()
        }
    } catch { [void](Show-YumOpenProblem -What 'Startup apps' -ErrorInfo $_ -Context 'Startup apps page failed' -OnRetry { Show-YumStartupApps }) }   # 5.28.9 (TODO 174)
}

#------------------------------------------------------------------ 5.28.4 (GitHub #26): advanced startup inventory
# Read-only, like Sysinternals Autoruns: every category is read in the background (Core\StartupInventory.ps1) and
# shown as it arrives; filters never drop data (Hide Microsoft / Show all). No button here changes anything.
function Update-YumInventoryCategoryBox {
    param([hashtable]$State)
    $cb=$State.Ui.Category; $keep=[string]$(if($cb.SelectedItem){$cb.SelectedItem.Tag}else{''})
    $State.Filling=$true
    try{
        $cb.Items.Clear()
        $all=New-Object System.Windows.Controls.ComboBoxItem; $all.Content=('Everything ({0})' -f @($State.Rows).Count); $all.Tag=''; [void]$cb.Items.Add($all)
        foreach($c in $script:YumInventoryCategories){
            $res=$State.Results[$c]
            $txt=if($null -eq $res){ '{0} - not read yet' -f $script:YumInventoryLabels[$c] }else{ $n=@($res.Rows).Count; switch([string]$res.Status){ 'Complete'{ '{0} ({1})' -f $script:YumInventoryLabels[$c],$n } 'Partial'{ '{0} ({1}, partial)' -f $script:YumInventoryLabels[$c],$n } 'AccessDenied'{ '{0} - access denied' -f $script:YumInventoryLabels[$c] } default{ '{0} - not available' -f $script:YumInventoryLabels[$c] } } }
            $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=$txt; $it.Tag=$c; [void]$cb.Items.Add($it)
        }
        $sel=0; for($i=0;$i -lt $cb.Items.Count;$i++){ if([string]$cb.Items[$i].Tag -eq $keep){ $sel=$i } }; $cb.SelectedIndex=$sel
    }finally{ $State.Filling=$false }
}

function Update-YumInventoryList {
    param([hashtable]$State)
    $ui=$State.Ui
    $cat=[string]$(if($ui.Category.SelectedItem){$ui.Category.SelectedItem.Tag}else{''})
    $scope=[string]$(if($ui.Scope.SelectedItem){$ui.Scope.SelectedItem.Tag}else{''})
    $q=([string]$ui.Search.Text).Trim()
    $hideMs=[bool]$ui.HideMicrosoft.IsChecked; $unsigned=[bool]$ui.OnlyUnsigned.IsChecked; $onOnly=[bool]$ui.OnlyOn.IsChecked
    $rows=@($State.Rows | Where-Object {
        (-not $cat -or $_.Category -eq $cat) -and
        (-not $scope -or ([string]$_.Scope).StartsWith($scope)) -and
        (-not $hideMs -or -not $_.Microsoft) -and
        (-not $unsigned -or ([string]$_.Signature -ne 'Valid' -and [string]$_.Signature -ne 'No file')) -and
        (-not $onOnly -or $_.Enabled) -and
        (-not $q -or ('{0} {1} {2} {3}' -f $_.Name,$_.File,$_.Publisher,$_.Command).IndexOf($q,[StringComparison]::OrdinalIgnoreCase) -ge 0) })
    if($State.SortBy){ $k=$State.SortBy; $rows=@($rows | Sort-Object -Property @{Expression={[string]$_.$k}} -Descending:$State.SortDown) }
    $ui.Items.ItemsSource=$null; $ui.Items.ItemsSource=$rows
    $hidden=@($State.Rows | Where-Object { (-not $cat -or $_.Category -eq $cat) }).Count-$rows.Count
    # Say plainly how complete this is: never let an empty list look like "nothing there".
    $note=''
    if($cat){
        $res=$State.Results[$cat]
        $note=if($null -eq $res){ 'Not read yet.' }else{ switch([string]$res.Status){ 'Complete'{ 'Read completely.' } 'Partial'{ 'Partly read: '+$res.Message } 'AccessDenied'{ 'Access denied: '+$res.Message+' Nothing is shown because it could not be read - not because nothing is there.' } default{ 'Not available: '+$res.Message } } }
    } else {
        $part=@($script:YumInventoryCategories | Where-Object { $r=$State.Results[$_]; $null -eq $r -or [string]$r.Status -ne 'Complete' } | ForEach-Object { $script:YumInventoryLabels[$_] })
        $note=if($part.Count){ 'Not read completely: '+($part -join ', ')+'. Pick one above to see why.' }else{ 'Every category was read completely.' }
    }
    $ui.CategoryNote.Text=('{0} shown{1}. {2}' -f $rows.Count,$(if($hidden -gt 0){' ({0} hidden by the filters)' -f $hidden}else{''}),$note)
}

function Update-YumInventoryDetails {
    param([hashtable]$State)
    $ui=$State.Ui; $r=$ui.Items.SelectedItem
    if($null -eq $r){ $ui.DBody.Visibility='Collapsed'; $ui.DTitle.Text='Click an entry'; $ui.DWhy.Text='Pick an entry to see why it starts, where Windows keeps it and who signed its file.'; return }
    $ui.DBody.Visibility='Visible'; $ui.DHash.Visibility='Collapsed'
    $ui.DTitle.Text=[string]$r.Name
    $ui.DWhy.Text=('{0}: {1}{2}{3}' -f $r.CategoryText,$r.Trigger,$(if(-not $r.Enabled -and [string]$r.Trigger -notmatch 'turned off'){' - currently turned off'}else{''}),$(if($r.Extra){'. '+$r.Extra}else{''}))
    $t=Get-YumAutostartThreatNote -Row $r
    $ui.DThreat.Text=if($t){ 'YUMRAM''s threat check: '+$t+'. Run a virus scan in Security to be sure.' }else{ 'YUMRAM''s threat check sees nothing unusual in the command.' }
    try{ $ui.DThreat.Foreground=$ui.DThreat.FindResource($(if($t){'Warning'}else{'TextMuted'})) }catch{}
    $ui.DCommand.Text=$(if([string]$r.Command){[string]$r.Command}else{'(none)'})
    $ui.DFile.Text=$(if([string]$r.File){'{0}{1}' -f $r.File,$(if($r.Version){'  (version '+$r.Version+')'}else{''})}else{'(no file)'})
    $ui.DSigner.Text=switch -Regex ([string]$r.Signature){ '^Valid$'{ '{0} - valid signature{1}' -f $r.Publisher,$(if($r.Microsoft){' (Microsoft)'}else{''}) } '^Unsigned$'{ 'Not signed{0}' -f $(if($r.Publisher){' - the file says '+$r.Publisher}else{''}) } default{ [string]$r.Signature+$(if($r.Publisher){' - '+$r.Publisher}else{''}) } }
    $ui.DSource.Text=[string]$r.Source
    $ui.DScope.Text=('{0}{1}' -f $r.Scope,$(if($r.Account){' - runs as '+$r.Account}else{''}))
    $has=([string]$r.File -match '^[A-Za-z]:\\' -and [IO.File]::Exists([string]$r.File))
    $ui.OpenFile.IsEnabled=$has; $ui.ShowHash.IsEnabled=$has
}

function Start-YumInventoryLoad {
    param([hashtable]$State)
    if($State.Busy){ return }
    $State.Busy=$true; $State.Rows=@(); $State.Results=@{}
    $ui=$State.Ui; $ui.BusyStrip.Visibility='Visible'; $ui.BusyBar.IsIndeterminate=$true; $ui.BusyText.Text='Reading…'; $ui.Reload.IsEnabled=$false
    Update-YumInventoryCategoryBox -State $State; Update-YumInventoryList -State $State
    $sync=[hashtable]::Synchronized(@{Category='';Done=0;Total=0;Stage='';Results=[Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList));Finished=$false})
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,$S) try{ [void][YumRamBackground]::Enter() }catch{};
        . (Join-Path $Root 'Core\StartupInventory.ps1')
        $cache=@{}
        try{ foreach($c in $script:YumInventoryCategories){ foreach($r in @(Get-YumAutostartInventory -Categories $c -Progress $S -Cache $cache)){ [void]$S.Results.Add($r) } } }finally{ $S.Finished=$true }
    }).AddArgument([string]$script:Yum.Root).AddArgument($sync)
    $State.Job=@{Ps=$ps;Handle=$ps.BeginInvoke();Sync=$sync;Taken=0}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(350); $t.Tag=$State
    $State.Timer=$t
    $t.Add_Tick({param($s,$e)
        $st=$s.Tag; $j=$st.Job; if($null -eq $j){ $s.Stop(); return }
        $sy=$j.Sync; $changed=$false
        while($j.Taken -lt $sy.Results.Count){
            $res=$sy.Results[$j.Taken]; $j.Taken++
            $st.Results[[string]$res.Category]=$res; $st.Rows=@($st.Rows)+@($res.Rows); $changed=$true
        }
        if($changed){ Update-YumInventoryCategoryBox -State $st; Update-YumInventoryList -State $st }
        $lbl=[string]$script:YumInventoryLabels[[string]$sy.Category]
        if([int]$sy.Total -gt 0 -and [string]$sy.Stage -eq 'checking signatures'){ $st.Ui.BusyBar.IsIndeterminate=$false; $st.Ui.BusyBar.Value=[Math]::Min(100,100*[int]$sy.Done/[int]$sy.Total); $st.Ui.BusyText.Text=('{0}: checking signatures {1} of {2}…' -f $lbl,$sy.Done,$sy.Total) }
        else{ $st.Ui.BusyBar.IsIndeterminate=$true; $st.Ui.BusyText.Text=('Reading {0}…' -f $lbl) }
        if([bool]$sy.Finished -and $j.Handle.IsCompleted -and $j.Taken -ge $sy.Results.Count){
            $s.Stop(); try{ [void]$j.Ps.EndInvoke($j.Handle) }catch{}; try{ $j.Ps.Dispose() }catch{}
            $st.Job=$null; $st.Busy=$false; $st.Ui.BusyStrip.Visibility='Collapsed'; $st.Ui.Reload.IsEnabled=$true
            $st.Ui.Details.Text=('{0} entries in {1} categories. Read-only: nothing was changed.' -f @($st.Rows).Count,$st.Results.Count)
        }
    })
    $t.Start()
}

function Stop-YumInventoryLoad {
    param([hashtable]$State,[string]$Why='Stopped. What was read so far is shown; the rest is marked "not read yet".')
    try{ if($State['Timer']){ $State.Timer.Stop() } }catch{}
    $j=$State['Job']
    if($null -ne $j){ try{ [void]$j.Ps.BeginStop($null,$null) }catch{}; $State.Job=$null }
    $State.Busy=$false
    try{ $State.Ui.BusyStrip.Visibility='Collapsed'; $State.Ui.Reload.IsEnabled=$true; $State.Ui.Details.Text=$Why; Update-YumInventoryCategoryBox -State $State; Update-YumInventoryList -State $State }catch{}
}

function Export-YumInventory {
    param([hashtable]$State)
    if(@($State.Rows).Count -eq 0){ $State.Ui.Details.Text='Nothing to save yet.'; return }
    $dlg=New-Object Microsoft.Win32.SaveFileDialog; $dlg.Title='Save the startup inventory'; $dlg.Filter='CSV file (*.csv)|*.csv'; $dlg.FileName=('YUMRAM startup inventory {0}.csv' -f (Get-Date -Format 'yyyy-MM-dd'))
    if(-not $dlg.ShowDialog($State.Window)){ return }
    $State.Rows | Select-Object CategoryText,Name,EnabledText,Trigger,Scope,Account,Command,File,Publisher,Signature,Microsoft,Version,Source,Extra | Export-Csv -LiteralPath $dlg.FileName -NoTypeInformation -Encoding UTF8
    $status=@($script:YumInventoryCategories | ForEach-Object { $r=$State.Results[$_]; '{0}: {1}' -f $script:YumInventoryLabels[$_],$(if($r){[string]$r.Status}else{'not read'}) }) -join '; '
    $State.Ui.Details.Text=('Saved {0} entries ({1}).' -f @($State.Rows).Count,$status)
}

function Show-YumStartupInventory {
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\StartupInventory.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}; foreach($n in 'RestartAdmin','Export','Reload','BusyStrip','Cancel','BusyText','BusyBar','Category','Scope','HideMicrosoft','OnlyUnsigned','OnlyOn','Search','SearchHint','CategoryNote','Items','DTitle','DWhy','DBody','DThreat','DCommand','DFile','DSigner','DSource','DScope','DHash','OpenFile','ShowHash','CopyDetails','OpenSecurity','Close','Details'){ $ui[$n]=$window.FindName($n) }
        $state=@{Window=$window;Ui=$ui;Rows=@();Results=@{};Busy=$false;Job=$null;Timer=$null;Filling=$false;SortBy='';SortDown=$false;GoSecurity=$false}
        foreach($n in @($ui.Keys)){ try{ $ui[$n].Tag=$state }catch{} }
        if(Test-YumIsElevated){ $ui.RestartAdmin.Visibility='Collapsed' }
        $ui.RestartAdmin.Add_Click({ try{ [void](Restart-YumAsAdministrator) }catch{} })
        $ui.Reload.Add_Click({param($s,$e) try{ Start-YumInventoryLoad -State $s.Tag }catch{ Write-YumLogException -Context 'Startup inventory failed' -Exception $_.Exception } })
        $ui.Cancel.Add_Click({param($s,$e) Stop-YumInventoryLoad -State $s.Tag })
        $ui.Export.Add_Click({param($s,$e) try{ Export-YumInventory -State $s.Tag }catch{ try{Write-YumLogException -Context 'Startup inventory export' -Exception $_.Exception}catch{}; $s.Tag.Ui.Details.Text=('The list couldn''t be saved. {0}' -f (ConvertTo-YumPlainError $_)) } })
        $ui.Category.Add_SelectionChanged({param($s,$e) if(-not $s.Tag.Filling){ try{ Update-YumInventoryList -State $s.Tag }catch{} } })
        $ui.Scope.Add_SelectionChanged({param($s,$e) if($null -ne $s.Tag){ try{ Update-YumInventoryList -State $s.Tag }catch{} } })
        foreach($c in 'HideMicrosoft','OnlyUnsigned','OnlyOn'){ $ui[$c].Add_Click({param($s,$e) try{ Update-YumInventoryList -State $s.Tag }catch{} }) }
        $ui.Search.Add_TextChanged({param($s,$e) try{ $s.Tag.Ui.SearchHint.Visibility=$(if([string]$s.Text){'Collapsed'}else{'Visible'}); Update-YumInventoryList -State $s.Tag }catch{} })
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumInventoryDetails -State $s.Tag }catch{} })
        $ui.Items.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,[System.Windows.RoutedEventHandler]{param($s,$e)
            try{ $h=$e.OriginalSource; if($h -is [System.Windows.Controls.GridViewColumnHeader] -and [string]$h.Tag){ $st=$s.Tag; $k=[string]$h.Tag; if($st.SortBy -eq $k){ $st.SortDown=-not $st.SortDown }else{ $st.SortBy=$k; $st.SortDown=$false }; Update-YumInventoryList -State $st } }catch{} })
        $ui.OpenFile.Add_Click({param($s,$e) try{ $r=$s.Tag.Ui.Items.SelectedItem; if($r -and [IO.File]::Exists([string]$r.File)){ Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList ('/select,"{0}"' -f $r.File) } }catch{} })
        $ui.ShowHash.Add_Click({param($s,$e) try{ $st=$s.Tag; $r=$st.Ui.Items.SelectedItem; if($r){ $h=(Get-FileHash -LiteralPath ([string]$r.File) -Algorithm SHA256).Hash; $st.Ui.DHash.Text=('SHA-256: '+$h); $st.Ui.DHash.Visibility='Visible' } }catch{ $s.Tag.Ui.DHash.Text=('The file couldn''t be read. '+(ConvertTo-YumPlainError $_)); $s.Tag.Ui.DHash.Visibility='Visible' } })
        $ui.CopyDetails.Add_Click({param($s,$e) try{ $r=$s.Tag.Ui.Items.SelectedItem; if($r){ [System.Windows.Clipboard]::SetText((@('Name: '+$r.Name,'Kind: '+$r.CategoryText,'Why: '+$r.Trigger,'On: '+$r.EnabledText,'Command: '+$r.Command,'File: '+$r.File,'Version: '+$r.Version,'Publisher: '+$r.Publisher,'Signature: '+$r.Signature,'Scope: '+$r.Scope,'Account: '+$r.Account,'Source: '+$r.Source) -join [Environment]::NewLine)); $s.Tag.Ui.Details.Text='Details copied.' } }catch{} })
        $ui.OpenSecurity.Add_Click({param($s,$e) $s.Tag.GoSecurity=$true; $s.Tag.Window.Close() })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        $window.Tag=$state
        $window.Add_Closed({param($s,$e) try{ Stop-YumInventoryLoad -State $s.Tag -Why '' }catch{} })
        $window.Add_ContentRendered({param($s,$e) try{ Start-YumInventoryLoad -State $s.Tag }catch{ Write-YumLogException -Context 'Startup inventory failed' -Exception $_.Exception } })
        $window.Owner=$script:Yum.Window
        try{ Set-YumListFill -Root $window }catch{}   # 5.28.9: the columns fit the smallest window; the name column takes the room a wider one adds
        [void]$window.ShowDialog()
        if($state.GoSecurity){ try{ Open-YumPage -Key 'Security' }catch{ try{ Show-YumSecurity }catch{} } }
    }catch{ [void](Show-YumOpenProblem -What 'The startup inventory' -ErrorInfo $_ -Context 'Startup inventory failed' -OnRetry { Show-YumStartupInventory }) }   # 5.28.9 (TODO 174)
}
