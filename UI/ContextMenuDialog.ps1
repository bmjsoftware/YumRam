#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4: the Right-click menu window (opened from the Startup page). Core\ContextMenu.ps1 reads and changes the entries;
# reading takes about a second (file versions of every add-on), so it runs in a background runspace like other pages.

function ConvertTo-YumMenuRow {
    param($Entry)
    $Entry | Add-Member -NotePropertyName IsOn -NotePropertyValue (-not [bool]$Entry.Off) -Force
    $Entry | Add-Member -NotePropertyName StateText -NotePropertyValue $(if($Entry.Off){'Hidden'}else{'Shows'}) -Force
    return $Entry
}

function Get-YumMenuEffectText {
    param($Entry)
    $where=([string]$Entry.Where).ToLowerInvariant()
    if([string]$Entry.OffBy -eq 'Other'){ return 'It was turned off by another program or for all users of this PC, so YUMRAM leaves it as it is.' }
    $t=if($Entry.Kind -eq 'Handler'){
        '{0} stops adding its items when you right-click ({1}). The program itself keeps working, and File Explorer no longer loads this add-on - right-clicking can get a little faster.' -f $Entry.Label,$where
    }else{
        '"{0}" disappears from the menu when you right-click ({1}). The program itself is not changed and still opens normally.' -f $Entry.Label,$where
    }
    if($Entry.Missing){ $t='YUMRAM didn''t find the program behind it. It may be a leftover, or on a drive that isn''t connected. You can turn the entry on again here. '+$t }
    if($Entry.Off){ $t='It is turned off now. Turn on puts it back exactly as it was.' }
    return $t
}

function Update-YumMenuDetails {
    param([hashtable]$State)
    $ui=$State.Ui; $e=$ui.Items.SelectedItem
    if($null -eq $e){ $ui.ExplainTitle.Text='Click an entry'; $ui.ExplainSub.Text=''; $ui.ExplainBody.Visibility='Collapsed'; return }
    $ui.ExplainTitle.Text=[string]$e.Label
    $ui.ExplainSub.Text=('{0}  •  {1}' -f $e.Publisher,$(if($e.Kind -eq 'Handler'){'menu add-on'}else{'menu command'}))
    $ui.ExplainAdvice.Text=$(if($e.Missing){'Your call: YUMRAM didn''t find the program behind it, so it may be a leftover.'}elseif($e.Off){'Hidden from your right-click menu.'}else{'Your call: turn it off if you never use it from the right-click menu.'})
    $ui.ExplainEffect.Text=Get-YumMenuEffectText -Entry $e
    $ui.ExplainPath.Text=('{0}{1}' -f $e.File,$(if($e.Kind -eq 'Handler'){"`nAdd-on class "+$e.Clsid}else{"`nCommand "+$e.Key}))
    $ui.Toggle.Content=$(if($e.Off){'Turn on'}else{'Turn off'})
    $ui.Toggle.IsEnabled=([string]$e.OffBy -ne 'Other')
    $ui.OpenLocation.IsEnabled=[IO.File]::Exists([string]$e.File)
    $ui.ExplainBody.Visibility='Visible'
}

function Start-YumMenuLoad {
    param([hashtable]$State,[string]$KeepId='')
    if($State.Job){ return }
    $ui=$State.Ui; $ui.Reload.IsEnabled=$false
    if(-not @($ui.Items.ItemsSource).Count){ $ui.Empty.Text='Reading the right-click menu…'; $ui.Empty.Visibility='Visible' }
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root) . (Join-Path $Root 'Core\ContextMenu.ps1'); @(Get-YumContextMenuEntries) }.ToString()).AddArgument([string]$script:Yum.Root)
    $State.Job=@{Ps=$ps;Handle=$ps.BeginInvoke();Keep=$KeepId;Started=Get-Date}
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(200); $t.Tag=$State; $State.Timer=$t
    $t.Add_Tick({param($s,$e)
        $st=$s.Tag; $j=$st.Job; if($null -eq $j){ $s.Stop(); return }
        $late=$false
        if(-not $j.Handle.IsCompleted){ if(((Get-Date)-[datetime]$j.Started).TotalSeconds -lt 60){ return }; $late=$true; try{ $j.Ps.Stop() }catch{} }
        $s.Stop(); $st.Job=$null; $rows=@(); $failed=$late
        try{ $rows=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ } | ForEach-Object { ConvertTo-YumMenuRow $_ }) }catch{ $failed=$true; try{ Write-YumLogException -Context 'Right-click menu could not be read' -Exception $_.Exception }catch{} }
        try{ if($j.Ps.HadErrors -and -not $rows.Count){ $failed=$true } }catch{}
        try{ $j.Ps.Dispose() }catch{}
        $rows=@($rows | Sort-Object @{Expression={[int][bool]$_.Off}},@{Expression={[string]$_.Label}})
        $ui2=$st.Ui; $ui2.Items.ItemsSource=$null; $ui2.Items.ItemsSource=$rows; $ui2.Reload.IsEnabled=$true
        # 5.28.8 (QA): a read that failed or ran out of time is never shown as "nothing added".
        $ui2.Empty.Text=$(if($failed){'YUMRAM could not read the right-click menu this time, so nothing is shown. Press Reload to try again.'}else{'No program has added anything to your right-click menu.'})
        $ui2.Empty.Visibility=$(if($rows.Count){'Collapsed'}else{'Visible'})
        if($j.Keep){ foreach($r in $rows){ if([string]$r.Id -eq $j.Keep){ $ui2.Items.SelectedItem=$r; break } } }
        Update-YumMenuDetails -State $st
    })
    $t.Start()
}

function Invoke-YumMenuToggle {
    param([hashtable]$State)
    $ui=$State.Ui; $e=$ui.Items.SelectedItem; if($null -eq $e -or $State.Job){ return }
    $on=[bool]$e.Off
    $why=''; try{ $why=Set-YumContextMenuEntry -Entry $e -On $on }catch{ $why=$_.Exception.Message }
    if($why){ $ui.Details.Text=$why }
    else{
        $ui.Details.Text=('{0}: {1}.{2}' -f $(if($on){'Turned on'}else{'Turned off'}),$e.Label,$(if($e.Kind -eq 'Handler'){' File Explorer picks this up when it restarts.'}else{' Shows in new right-click menus.'}))
        try{ Write-YumLog ('Right-click menu: {0} {1} ({2}).' -f $(if($on){'turned on'}else{'turned off'}),$e.Label,$e.Id) }catch{}
        if($e.Kind -eq 'Handler'){ $ui.RestartExplorer.Visibility='Visible' }
    }
    Start-YumMenuLoad -State $State -KeepId ([string]$e.Id)
}

function Show-YumContextMenuCleaner {
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\ContextMenu.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}; foreach($n in 'Reload','Items','Empty','ExplainTitle','ExplainSub','ExplainAdvice','ExplainBody','ExplainEffect','ExplainPath','Toggle','OpenLocation','Close','RestartExplorer','Details'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "Right-click menu window: $n is missing." } }
        $state=@{Window=$window;Ui=$ui;Job=$null;Timer=$null}
        foreach($n in @($ui.Keys)){ try{ $ui[$n].Tag=$state }catch{} }
        $ui.Reload.Add_Click({param($s,$e) Start-YumMenuLoad -State $s.Tag -KeepId $(if($s.Tag.Ui.Items.SelectedItem){[string]$s.Tag.Ui.Items.SelectedItem.Id}else{''}) })
        $ui.Items.Add_SelectionChanged({param($s,$e) try{ Update-YumMenuDetails -State $s.Tag }catch{} })
        $ui.Toggle.Add_Click({param($s,$e) try{ Invoke-YumMenuToggle -State $s.Tag }catch{ Write-YumLogException -Context 'Right-click menu change failed' -Exception $_.Exception } })
        $ui.OpenLocation.Add_Click({param($s,$e) $r=$s.Tag.Ui.Items.SelectedItem; if($r -and [IO.File]::Exists([string]$r.File)){ Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList ('/select,"{0}"' -f $r.File) } })
        # 5.28.5: ask first (it closes every folder window and stops copies in progress), and no frozen window while it restarts.
        $ui.RestartExplorer.Add_Click({param($s,$e) try{
            $ans=[System.Windows.MessageBox]::Show([System.Windows.Window]::GetWindow($s),"Restart File Explorer now?`n`nOpen folder windows close, and a file copy or move that is still running stops. The taskbar disappears for a few seconds and comes back by itself.`n`nWait until copies have finished, then press OK.",'YUMRAM - Right-click menu',[System.Windows.MessageBoxButton]::OKCancel,[System.Windows.MessageBoxImage]::Question)
            if($ans -ne [System.Windows.MessageBoxResult]::OK){ return }
            Restart-YumFileExplorer -NoWait; $s.IsEnabled=$false; $s.Tag.Ui.Details.Text='Restarting File Explorer…'
            $tm=New-Object System.Windows.Threading.DispatcherTimer; $tm.Interval=[TimeSpan]::FromSeconds(4); $tm.Tag=$s
            $tm.Add_Tick({param($x,$y) $x.Stop(); $b=$x.Tag; try{ Start-YumFileExplorerIfGone; $b.Tag.Ui.Details.Text='File Explorer restarted - the right-click menu is up to date.'; $b.Visibility='Collapsed' }catch{ try{Write-YumLogException -Context 'Right-click menu: restart File Explorer' -Exception $_.Exception}catch{}; $b.Tag.Ui.Details.Text=('File Explorer couldn''t restart. {0}' -f (ConvertTo-YumPlainError $_)) }; $b.IsEnabled=$true })
            $tm.Start()
        }catch{ try{Write-YumLogException -Context 'Right-click menu: restart File Explorer' -Exception $_.Exception}catch{}; $s.Tag.Ui.Details.Text=('File Explorer couldn''t restart. {0}' -f (ConvertTo-YumPlainError $_)) } })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        $window.Tag=$state
        $window.Add_Closed({param($s,$e) $st=$s.Tag; try{ if($st.Timer){ $st.Timer.Stop() }; if($st.Job){ $st.Job.Ps.Stop(); $st.Job.Ps.Dispose() } }catch{} })
        $window.Add_ContentRendered({param($s,$e) try{ Start-YumMenuLoad -State $s.Tag }catch{ Write-YumLogException -Context 'Right-click menu could not be read' -Exception $_.Exception } })
        $window.Owner=$script:Yum.Window
        [void]$window.ShowDialog()
    }catch{ [void](Show-YumOpenProblem -What 'The right-click menu window' -ErrorInfo $_ -Context 'Right-click menu window failed' -OnRetry { Show-YumContextMenuCleaner }) }   # 5.28.9 (TODO 174): plain words, the error goes to the log
}
