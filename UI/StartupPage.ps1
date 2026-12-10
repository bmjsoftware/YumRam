#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.7: Startup apps page (Core\Startup.ps1 does the work). Hosted in the main window like the other pages.

function ConvertTo-YumStartupRow {
    param($App)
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
    # 5.15.2: say plainly what to do (user report: hard to tell recommended / your call / keep).
    $label=switch([string]$App.Suggestion){'Turn off'{'Turn off (recommended)'};'Keep'{'Keep on (required)'};'Careful'{'Keep on (device)'};default{'Your call'}}
    $App | Add-Member -NotePropertyName AdviceLabel -NotePropertyValue $label -Force
    return $App
}

function Update-YumStartupList {
    param([hashtable]$State,[string]$KeepName='')
    $ui=$State.Ui
    # 5.15: Run keys + Startup folders at once; Store apps and sign-in tasks come from a background read.
    $all=@(Get-YumStartupApps -SkipExtras)+@($State['Extras'] | Where-Object { $null -ne $_ })
    $apps=@($all | Sort-Object @{Expression={[int](-not $_.Enabled)}},@{Expression={-[double]$_.MemoryMB}},Friendly | ForEach-Object { ConvertTo-YumStartupRow -App $_ })
    $State.Apps=$apps
    $ui.Items.ItemsSource=$null
    $ui.Items.ItemsSource=$apps
    $on=@($apps|Where-Object{$_.Enabled})
    $ui.SumOn.Text=[string]$on.Count
    $ui.SumOff.Text=[string]@($apps|Where-Object{-not $_.Enabled}).Count
    $ramMB=[double](@($on|Measure-Object -Property MemoryMB -Sum).Sum)
    $ui.SumRam.Text=if($ramMB -ge 1024){'{0:N1} GB' -f ($ramMB/1024)}else{'{0:N0} MB' -f $ramMB}
    $ui.SumSuggest.Text=[string]@($on|Where-Object{$_.Suggestion -eq 'Turn off'}).Count
    $ready=$null; try{ $ready=Get-YumReadySummary }catch{}
    $ui.Details.Text=('{0} startup apps found • same list and on/off switch as Task Manager{2} • checked {1:T}' -f $apps.Count,(Get-Date),$(if($ready -and $ready.Text){' • '+$ready.Text}else{''}))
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
        foreach($p in @(Get-Process -ErrorAction SilentlyContinue)){ $path=$null;try{$path=$p.Path}catch{}; if([string]::IsNullOrWhiteSpace($path)){continue}; $k=$path.ToLowerInvariant(); if(-not $byPath.ContainsKey($k)){$byPath[$k]=[pscustomobject]@{Bytes=[int64]0;Count=0}}; $byPath[$k].Bytes+=[int64]$p.WorkingSet64;$byPath[$k].Count++ }
        @(Get-YumStoreStartupTasks -ByPath $byPath)+@(Get-YumSignInTasks -ByPath $byPath)
    }.ToString()).AddArgument($script:Yum).AddArgument([string]$script:Yum.Root)
    $State['ExtrasPs']=$ps;$State['ExtrasHandle']=$ps.BeginInvoke();$State['ExtrasKeep']=$KeepName
    $State.Ui.Details.Text='Also checking Store apps and tasks that run when you sign in…'
    $t=New-Object System.Windows.Threading.DispatcherTimer;$t.Interval=[TimeSpan]::FromMilliseconds(300);$t.Tag=$State
    $t.Add_Tick({param($s,$e)
        $st=$s.Tag; if(-not $st['ExtrasHandle'].IsCompleted){return}
        $s.Stop()
        try{ $st['Extras']=@($st['ExtrasPs'].EndInvoke($st['ExtrasHandle'])) }catch{ $st['Extras']=@(); try{Write-YumLogException -Context 'Startup extras failed' -Exception $_.Exception}catch{} }
        try{$st['ExtrasPs'].Dispose()}catch{}; $st['ExtrasPs']=$null
        try{ Update-YumStartupList -State $st -KeepName ([string]$st['ExtrasKeep']) }catch{}
    })
    $t.Start()
}

function Update-YumStartupExplanation {
    param([hashtable]$State)
    $ui=$State.Ui;$a=$ui.Items.SelectedItem
    if($null -eq $a){ $ui.ExplainTitle.Text='Click a program';$ui.ExplainSub.Text='';$ui.ExplainAdvice.Text='Pick a program to see what it is, what it is for, how much RAM it uses right now, and whether it is safe to stop it from starting with Windows.';$ui.ExplainBody.Visibility='Collapsed';return }   # 5.15.2: no leftover text from the last selection
    $ui.ExplainBody.Visibility='Visible'
    $ui.ExplainTitle.Text=[string]$a.Friendly
    $ui.ExplainSub.Text=('{0}  •  {1}' -f $a.Publisher,$(if($a.Enabled){'starts with Windows'}else{'does not start with Windows'}))
    $ui.ExplainAdvice.Text=[string]$a.Advice
    # 5.15.2: what it is for (which device / feature), so the advice makes sense.
    try{ $pp=Get-YumPurpose -Name ([string]$a.Name) -Path ([string]$a.ExePath) -Publisher ([string]$a.Publisher) -DisplayName ([string]$a.Friendly); if($pp.Text){ $ui.ExplainAdvice.Text=('{0}{1}{1}{2}' -f $pp.Text,[Environment]::NewLine,[string]$a.Advice) } }catch{}
    $ui.ExplainNow.Text=if($a.Running){('Running and using {0} of RAM ({1} process{2}).' -f $a.MemoryText,$a.ProcessCount,$(if([int]$a.ProcessCount -eq 1){''}else{'es'}))}else{'Not running right now, so it is not using any RAM.'}
    $ui.ExplainEffect.Text=if($a.Enabled){'It will not open by itself next time you sign in, so it will not use RAM in the background. It stays installed - open it from the Start menu whenever you want. It keeps running until then if it is open now.'}else{'It is already off. Turning it back on makes it start by itself next time you sign in.'}
    $ui.ExplainPath.Text=if($a.ExePath){[string]$a.ExePath}else{[string]$a.Command}
    $ui.OpenLocation.IsEnabled=($a.FileExists -eq $true)
    if($a.Enabled){
        $ui.Toggle.Content='Turn off at startup'
        $ui.Toggle.IsEnabled=-not [bool]$a.Locked
        $ui.Toggle.ToolTip=if($a.Locked){'YUMRAM keeps security and anti-cheat software starting with Windows.'}else{'Uses the same switch as Task Manager. Nothing is deleted.'}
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
        foreach($n in 'Items','Reload','AdminPill','AdminText','SumOn','SumOff','SumRam','SumSuggest','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainNow','ExplainEffect','ExplainPath','Toggle','StartLater','OpenLocation','Close','Details'){$ui[$n]=$window.FindName($n);if($null -eq $ui[$n]){throw "Startup page control missing: $n"}}
        $state=@{Window=$window;Ui=$ui;Apps=@()}
        $window.Tag=$state
        foreach($c in 'Items','Reload','Toggle','StartLater','OpenLocation','Close'){$ui[$c].Tag=$state}
        $ui.StartLater.Add_Click({param($s,$e) try{ $st=$s.Tag;$a=$st.Ui.Items.SelectedItem;if($null -eq $a){return}; $r=Set-YumStartupDelay -App $a -On (-not [bool]$a.Delayed); $st.Ui.Details.Text=[string]$r.Reason; try{ Show-YumToast -Text ([string]$r.Reason) }catch{}; if($r.Success){ Update-YumStartupList -State $st -KeepName (Get-YumStartupAppKey $a); $st.Ui.Details.Text=[string]$r.Reason } }catch{ $s.Tag.Ui.Details.Text=$_.Exception.Message } })   # 5.27.0
        if(Test-YumIsElevated){$ui.AdminPill.Visibility='Collapsed'}else{$ui.AdminText.Text='Not administrator: "all users" apps are read-only'}
        $ui.Items.Add_SelectionChanged({param($s,$e)try{Update-YumStartupExplanation -State $s.Tag}catch{}})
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
    } catch { Write-YumLogException -Context 'Startup apps page failed' -Exception $_.Exception; Show-YumMessage -Message ("Startup apps could not be opened.`n`n{0}" -f $_.Exception.Message) -Title 'YUMRAM - Startup apps' -Buttons 'OK' -Icon 'Error' }
}
