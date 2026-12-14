#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #13): the per-game CPU profile editor (Settings > CPU and gaming > Per-game CPU profiles...).
# All checks live in Core\GameCpuProfiles.ps1; this file only shows them. Nothing is applied until Save.

function Get-YumGameCpuPriorityChoices {
    [ordered]@{ Unchanged='Leave as the game sets it (recommended)'; BelowNormal='Below normal'; Normal='Normal'; AboveNormal='Above normal'; High='High (asks first)' }
}

function New-YumGameCpuMap {
    # One small card per physical core with a tick box per logical processor. Returns the tick boxes.
    param($Panel,$Topology,$Window)
    $Panel.Children.Clear()
    $boxes=New-Object System.Collections.Generic.List[object]
    $cacheNo=@{}; $i=0; foreach($g in @($Topology.CacheGroups)){ $i++; $cacheNo[$g.Key]=$i }
    $n=0
    foreach($core in @($Topology.CoreKeys)){
        $members=@($Topology.Cpus | Where-Object { $_.Core -eq $core })
        if($members.Count -eq 0){ continue }
        $first=$members[0]
        $tags=@()
        if($Topology.Hybrid){ $tags+=$(if($first.Class -eq $Topology.MaxClass){'P'}else{'E'}) }
        if(@($Topology.CacheGroups).Count -gt 1){ $tags+=('cache {0}{1}' -f $cacheNo[$first.Cache],$(if($Topology.BigCache -eq $first.Cache){' (large)'}else{''})) }
        if($Topology.Groups -gt 1){ $tags+=('group {0}' -f $first.Group) }
        $card=New-Object System.Windows.Controls.Border
        $card.Margin='0,0,8,8'; $card.Padding='10,6'; $card.CornerRadius='8'; $card.BorderThickness='1'; $card.MinWidth=118
        try{ $card.BorderBrush=$Window.FindResource('Line'); $card.Background=$Window.FindResource('Surface') }catch{}
        $sp=New-Object System.Windows.Controls.StackPanel
        $h=New-Object System.Windows.Controls.TextBlock; $h.Text=('Core {0}{1}' -f $n,$(if($tags.Count){'  ·  '+($tags -join ' · ')}else{''})); $h.FontSize=12; $h.FontWeight='SemiBold'; $h.Margin='0,0,0,4'
        try{ $h.Foreground=$Window.FindResource('TextMuted') }catch{}
        [void]$sp.Children.Add($h)
        foreach($c in $members){
            $cb=New-Object System.Windows.Controls.CheckBox; $cb.Content=[string]$c.Label; $cb.Tag=[string]$c.Key; $cb.Margin='0,1,0,1'
            try{ $cb.Foreground=$Window.FindResource('Text') }catch{}
            [System.Windows.Automation.AutomationProperties]::SetName($cb,('{0}, core {1}' -f $c.Label,$n))
            if($c.Parked){ $cb.ToolTip='Parked by Windows right now (it wakes when needed).' }
            [void]$sp.Children.Add($cb); $boxes.Add($cb)
        }
        $card.Child=$sp; [void]$Panel.Children.Add($card); $n++
    }
    return $boxes.ToArray()
}

function Show-YumGameCpuProfiles {
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\GameCpuProfiles.xaml')
        $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    }catch{ Write-YumLogException -Context 'Per-game CPU profile window failed' -Exception $_.Exception; [void](Show-YumProblem -Heading 'The per-game CPU profiles window couldn''t open.' -ErrorInfo $_ -Context 'Per-game CPU profiles window' -ActionText 'Try again' -OnAction { Show-YumGameCpuProfiles }); return }   # 5.28.8: Try again and Copy details instead of a pointer to the log
    $ui=@{}
    foreach($n in 'Topology','ProfileList','NewProfile','DeleteProfile','Editor','Empty','ProfName','ProfEnabled','ProfPrograms','UseRunningGame','ProfPreset','PresetHelp','ModeCpuSets','ModeAffinity','ModeNone','CpuMap','ProfPriority','PriorityHelp','ProfDelay','ProfStatus','TestProfile','TestResult','Problem','ImportProfiles','ExportProfiles','Save','Close'){ $ui[$n]=$w.FindName($n) }
    $topo=Get-YumCpuTopology -Refresh
    $s=@{ Window=$w; Ui=$ui; Topo=$topo; Presets=@(Get-YumCpuPresets -Topology $topo); Profiles=(New-Object System.Collections.ArrayList); Index=-1; Loading=$false; Saved=''; Boxes=@() }
    foreach($p in @(Get-YumGameCpuProfiles)){ [void]$s.Profiles.Add($p) }
    $s.Saved=(ConvertTo-Json -InputObject @($s.Profiles.ToArray()) -Depth 6 -Compress)
    $w.Tag=$s
    $ui.Topology.Text=Get-YumCpuTopologyText -Topology $topo
    foreach($p in $s.Presets){ $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=[string]$p.Name; $it.Tag=[string]$p.Key; [void]$ui.ProfPreset.Items.Add($it) }
    $pc=Get-YumGameCpuPriorityChoices; foreach($k in $pc.Keys){ $it=New-Object System.Windows.Controls.ComboBoxItem; $it.Content=$pc[$k]; $it.Tag=$k; [void]$ui.ProfPriority.Items.Add($it) }
    $s.Boxes=@(New-YumGameCpuMap -Panel $ui.CpuMap -Topology $topo -Window $w)
    if(-not $topo.Supported){ foreach($k in 'ProfPreset','ModeCpuSets','ModeAffinity'){ $ui[$k].IsEnabled=$false }; $ui.ModeNone.IsChecked=$true }
    foreach($k in $ui.Keys){ if($ui[$k] -is [System.Windows.FrameworkElement]){ $ui[$k].Tag=$(if($ui[$k] -is [System.Windows.Controls.ComboBoxItem]){$ui[$k].Tag}else{$w}) } }
    foreach($b in $s.Boxes){ $b.Add_Click({ param($sender,$e) $st=[System.Windows.Window]::GetWindow($sender).Tag; if($st.Loading){ return }; Set-YumGameCpuPresetChoice -State $st -Key 'Custom' -KeepTicks }) }
    $ui.ProfPreset.Add_SelectionChanged({ param($sender,$e) $st=$sender.Tag.Tag; if($st.Loading){ return }; $k=[string]$sender.SelectedItem.Tag; Set-YumGameCpuPresetChoice -State $st -Key $k })
    foreach($m in 'ModeCpuSets','ModeAffinity','ModeNone'){ $ui[$m].Add_Checked({ param($sender,$e) $st=$sender.Tag.Tag; Update-YumGameCpuEditorState -State $st }) }
    $ui.ProfPriority.Add_SelectionChanged({ param($sender,$e)
        $st=$sender.Tag.Tag; if($st.Loading -or $null -eq $sender.SelectedItem){ return }
        if([string]$sender.SelectedItem.Tag -eq 'High'){
            $a=[System.Windows.MessageBox]::Show($st.Window,"High priority puts the game ahead of almost everything else, including some of Windows' own work. It rarely helps and can make sound, the mouse or the keyboard stutter, or other programs freeze while the game is busy.`n`nUse High for this game?",'High priority',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
            if($a -ne [System.Windows.MessageBoxResult]::Yes){ $st.Loading=$true; $sender.SelectedIndex=0; $st.Loading=$false }
        }
    })
    $ui.ProfileList.Add_SelectionChanged({ param($sender,$e)
        $st=$sender.Tag.Tag; if($st.Loading){ return }
        if(-not (Save-YumGameCpuEditor -State $st)){ $st.Loading=$true; $sender.SelectedIndex=$st.Index; $st.Loading=$false; return }
        Show-YumGameCpuProfileInEditor -State $st -Index $sender.SelectedIndex
    })
    $ui.NewProfile.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameCpuEditor -State $st)){ return }
        $game=''; try{ if($null -ne $script:Yum.GameSession){ $game=[string]$script:Yum.GameSession.Name } }catch{}
        $base=$(if($game){$game}else{'New profile'}); $name=$base; $i=2
        while(@($st.Profiles | Where-Object { $_.Name -ieq $name }).Count){ $name=('{0} {1}' -f $base,$i); $i++ }
        $p=New-YumGameCpuProfile -Name $name -Programs $(if($game){@($game.ToLowerInvariant())}else{@()})
        [void]$st.Profiles.Add($p); Update-YumGameCpuProfileList -State $st -Select ($st.Profiles.Count-1)
        $st.Ui.Problem.Text=$(if($game){''}else{'Type the game''s .exe name under Programs, or start the game and press "Use the game running now".'})
    })
    $ui.DeleteProfile.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if($st.Index -lt 0){ return }
        $p=$st.Profiles[$st.Index]
        $a=[System.Windows.MessageBox]::Show($st.Window,('Delete the profile "{0}"? If its game is running, YUMRAM puts its settings back when you press Save.' -f $p.Name),'Delete profile',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
        if($a -ne [System.Windows.MessageBoxResult]::Yes){ return }
        $st.Profiles.RemoveAt($st.Index); $st.Index=-1
        Update-YumGameCpuProfileList -State $st -Select ([math]::Min(0,$st.Profiles.Count-1))
    })
    $ui.UseRunningGame.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; $game=''; try{ if($null -ne $script:Yum.GameSession){ $game=[string]$script:Yum.GameSession.Name } }catch{}
        if(-not $game){ $st.Ui.Problem.Text='No game is detected right now. Start it (and turn on game detection under Games), or type its .exe name.'; return }
        $cur=@(([string]$st.Ui.ProfPrograms.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if(@($cur | Where-Object { $_ -ieq $game }).Count -eq 0){ $cur+=$game.ToLowerInvariant() }
        $st.Ui.ProfPrograms.Text=($cur -join ', '); $st.Ui.Problem.Text=''
    })
    $ui.Save.Add_Click({ param($sender,$e) $st=$sender.Tag.Tag; [void](Save-YumGameCpuAll -State $st) })
    $ui.TestProfile.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameCpuEditor -State $st)){ return }
        try{ $r=Start-YumGameCpuProfileTest -GameProfile $st.Profiles[$st.Index] -Topology $st.Topo; if($null -ne $r){ $st.Ui.Problem.Text=[string]$r.Reason } }catch{ try{Write-YumLogException -Context 'Game CPU profile test' -Exception $_.Exception}catch{}; $st.Ui.Problem.Text=('The test couldn''t start. {0}' -f (ConvertTo-YumPlainError $_)) }
    })
    $ui.ExportProfiles.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameCpuEditor -State $st)){ return }
        if($st.Profiles.Count -eq 0){ $st.Ui.Problem.Text='There are no profiles to export.'; return }
        $d=New-Object Microsoft.Win32.SaveFileDialog; $d.Filter='YUMRAM CPU profiles (*.json)|*.json'; $d.FileName='yumram-cpu-profiles.json'
        if(-not $d.ShowDialog($st.Window)){ return }
        try{ Export-YumGameCpuProfiles -Path $d.FileName -Profiles @($st.Profiles.ToArray()); $st.Ui.Problem.Text=('Exported {0} profile(s).' -f $st.Profiles.Count) }catch{ try{Write-YumLogException -Context 'Game CPU profiles export' -Exception $_.Exception}catch{}; $st.Ui.Problem.Text=('The profiles couldn''t be saved. {0}' -f (ConvertTo-YumPlainError $_)) }
    })
    $ui.ImportProfiles.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameCpuEditor -State $st)){ return }
        $d=New-Object Microsoft.Win32.OpenFileDialog; $d.Filter='YUMRAM CPU profiles (*.json)|*.json|All files (*.*)|*.*'
        if(-not $d.ShowDialog($st.Window)){ return }
        $r=Import-YumGameCpuProfiles -Path $d.FileName
        $added=0
        foreach($p in @($r.Profiles)){
            $name=$p.Name; $i=2; while(@($st.Profiles | Where-Object { $_.Name -ieq $name }).Count){ $name=('{0} ({1})' -f $p.Name,$i); $i++ }
            $p.Name=$name; [void]$st.Profiles.Add($p); $added++
        }
        Update-YumGameCpuProfileList -State $st -Select $(if($added){$st.Profiles.Count-$added}else{$st.Index})
        $msg=('Imported {0} profile(s) - press Save to use them.' -f $added)
        if(@($r.Problems).Count){ $msg+=(' Skipped: '+(@($r.Problems) -join ' ')) }
        $st.Ui.Problem.Text=$msg
    })
    $w.Add_Closing({ param($sender,$e)
        $st=$sender.Tag
        if(-not (Save-YumGameCpuEditor -State $st -Quiet)){
            $a=[System.Windows.MessageBox]::Show($sender,('The profile being edited is not valid, so it cannot be saved:' + "`n`n" + (@((ConvertTo-YumGameCpuProfile (Read-YumGameCpuEditor -State $st)).Problems) -join "`n") + "`n`n" + 'Close and lose the changes to it?'),'Per-game CPU profiles',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
            if($a -ne [System.Windows.MessageBoxResult]::Yes){ $e.Cancel=$true; return }
        }
        $now=(ConvertTo-Json -InputObject @($st.Profiles.ToArray()) -Depth 6 -Compress)
        if($now -ne $st.Saved){
            $a=[System.Windows.MessageBox]::Show($sender,'Save the changes to your per-game CPU profiles?','Per-game CPU profiles',[System.Windows.MessageBoxButton]::YesNoCancel,[System.Windows.MessageBoxImage]::Question)
            if($a -eq [System.Windows.MessageBoxResult]::Cancel){ $e.Cancel=$true; return }
            if($a -eq [System.Windows.MessageBoxResult]::Yes -and -not (Save-YumGameCpuAll -State $st)){ $e.Cancel=$true }
        }
    })
    $ui.Close.Add_Click({ param($sender,$e) $sender.Tag.Close() })
    Update-YumGameCpuProfileList -State $s -Select 0
    try{ $w.Owner=$script:Yum.Window }catch{}
    [void]$w.ShowDialog()
}

function Update-YumGameCpuProfileList {
    param($State,[int]$Select=-1)
    $ui=$State.Ui; $State.Loading=$true
    try{
        $ui.ProfileList.Items.Clear()
        foreach($p in $State.Profiles){
            $sp=New-Object System.Windows.Controls.StackPanel; $sp.Margin='4,3'
            $a=New-Object System.Windows.Controls.TextBlock; $a.Text=[string]$p.Name; $a.FontWeight='SemiBold'; $a.TextTrimming='CharacterEllipsis'
            $b=New-Object System.Windows.Controls.TextBlock; $b.Text=('{0}{1}' -f $(if($p.Enabled){''}else{'off  ·  '}),$(if(@($p.Programs).Count){(@($p.Programs) -join ', ')}else{'no program yet'})); $b.FontSize=12; $b.TextTrimming='CharacterEllipsis'
            try{ $b.Foreground=$State.Window.FindResource('TextMuted') }catch{}
            [void]$sp.Children.Add($a); [void]$sp.Children.Add($b)
            [void]$ui.ProfileList.Items.Add($sp)
        }
        Set-YumFirstStepButton -Button $ui.NewProfile -Empty (@($State.Profiles).Count -eq 0)   # 5.28.8 (group 7): filled while there is no profile
        if($Select -ge $State.Profiles.Count){ $Select=$State.Profiles.Count-1 }
        $ui.ProfileList.SelectedIndex=$Select
    }finally{ $State.Loading=$false }
    Show-YumGameCpuProfileInEditor -State $State -Index $Select
}

function Show-YumGameCpuProfileInEditor {
    param($State,[int]$Index)
    $ui=$State.Ui; $State.Index=$Index
    $has=($Index -ge 0 -and $Index -lt $State.Profiles.Count)
    $ui.Editor.Visibility=$(if($has){'Visible'}else{'Collapsed'}); $ui.Empty.Visibility=$(if($has){'Collapsed'}else{'Visible'}); $ui.DeleteProfile.IsEnabled=$has
    if(-not $has){ return }
    $p=$State.Profiles[$Index]; $State.Loading=$true
    try{
        $ui.ProfName.Text=[string]$p.Name; $ui.ProfEnabled.IsChecked=[bool]$p.Enabled
        $ui.ProfPrograms.Text=(@($p.Programs) -join ', '); $ui.ProfDelay.Text=[string][int]$p.DelaySeconds
        $ui.ModeCpuSets.IsChecked=([string]$p.Mode -eq 'CpuSets'); $ui.ModeAffinity.IsChecked=([string]$p.Mode -eq 'Affinity'); $ui.ModeNone.IsChecked=([string]$p.Mode -eq 'None')
        $sel=$null; for($i=0;$i -lt $ui.ProfPriority.Items.Count;$i++){ if([string]$ui.ProfPriority.Items[$i].Tag -eq [string]$p.Priority){ $sel=$i } }; $ui.ProfPriority.SelectedIndex=$(if($null -ne $sel){$sel}else{0})
        $key=[string]$p.Preset
        if(@($State.Presets | Where-Object { $_.Key -eq $key }).Count -eq 0){ $key='Custom' }   # e.g. a cache preset imported from another PC
        Set-YumGameCpuPresetChoice -State $State -Key $key -Ticks @($(if([string]$p.Preset -eq 'Custom'){ @($p.Cpus) }else{ @((Resolve-YumCpuSelection -GameProfile $p -Topology $State.Topo).Cpus | ForEach-Object { $_.Key }) }))
        $stt=Get-YumGameCpuStatus ([string]$p.Name)
        $ui.ProfStatus.Text=$(if($null -ne $stt){ ('Last time ({0:t}): {1}' -f [datetime]$stt.At,$stt.Text) }else{ 'Not applied yet this session.' })
        $tt=Get-YumGameCpuTestText -Name ([string]$p.Name); if($tt){ $ui.TestResult.Text=$tt }else{ $ui.TestResult.Text='Not tested yet. The test uses YUMRAM''s own test game, so check the result in the real game too.' }
    }finally{ $State.Loading=$false }
    Update-YumGameCpuEditorState -State $State
}

function Set-YumGameCpuPresetChoice {
    # Selects a preset and ticks what it means on this PC. -KeepTicks: the user ticked a box (now "Custom").
    param($State,[string]$Key,[string[]]$Ticks,[switch]$KeepTicks)
    $ui=$State.Ui; $was=$State.Loading; $State.Loading=$true
    try{
        for($i=0;$i -lt $ui.ProfPreset.Items.Count;$i++){ if([string]$ui.ProfPreset.Items[$i].Tag -eq $Key){ $ui.ProfPreset.SelectedIndex=$i } }
        $pre=@($State.Presets | Where-Object { $_.Key -eq $Key })[0]
        $ui.PresetHelp.Text=$(if($null -ne $pre){[string]$pre.Help}else{''})
        if(-not $KeepTicks){
            if($null -eq $Ticks){ $Ticks=@((Resolve-YumCpuSelection -GameProfile ([pscustomobject]@{Preset=$Key;Mode='CpuSets';Cpus=@()}) -Topology $State.Topo).Cpus | ForEach-Object { $_.Key }) }
            foreach($b in $State.Boxes){ $b.IsChecked=(@($Ticks) -contains [string]$b.Tag) }
        }
    }finally{ $State.Loading=$was }
}

function Update-YumGameCpuEditorState {
    param($State)
    $ui=$State.Ui; $none=[bool]$ui.ModeNone.IsChecked
    $ui.ProfPreset.IsEnabled=(-not $none -and $State.Topo.Supported); $ui.CpuMap.IsEnabled=(-not $none -and $State.Topo.Supported); $ui.CpuMap.Opacity=$(if($none){0.45}else{1})
}

function Read-YumGameCpuEditor {
    # The editor as a profile object (not yet validated).
    param($State)
    $ui=$State.Ui
    $key=$(if($null -ne $ui.ProfPreset.SelectedItem){[string]$ui.ProfPreset.SelectedItem.Tag}else{'All'})
    $mode=$(if([bool]$ui.ModeAffinity.IsChecked){'Affinity'}elseif([bool]$ui.ModeNone.IsChecked){'None'}else{'CpuSets'})
    $delay=0; [void][int]::TryParse(([string]$ui.ProfDelay.Text).Trim(),[ref]$delay); if(([string]$ui.ProfDelay.Text).Trim() -notmatch '^\d{1,3}$'){ $delay=-1 }
    [pscustomobject]@{ Name=([string]$ui.ProfName.Text).Trim(); Enabled=[bool]$ui.ProfEnabled.IsChecked
        Programs=@(([string]$ui.ProfPrograms.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        Mode=$mode; Preset=$key; Cpus=@($(if($key -eq 'Custom'){ @($State.Boxes | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag }) }else{ @() }))
        Priority=$(if($null -ne $ui.ProfPriority.SelectedItem){[string]$ui.ProfPriority.SelectedItem.Tag}else{'Unchanged'}); DelaySeconds=$delay }
}

function Save-YumGameCpuEditor {
    # Editor -> list. $false (and the reason shown) when the profile is not valid; -Quiet keeps what is there.
    param($State,[switch]$Quiet)
    if($State.Index -lt 0 -or $State.Index -ge $State.Profiles.Count){ return $true }
    $r=ConvertTo-YumGameCpuProfile (Read-YumGameCpuEditor -State $State)
    if(-not $r.Problems.Count -and [string]$r.Profile.Mode -ne 'None' -and [string]$r.Profile.Preset -ne 'All'){
        $sel=Resolve-YumCpuSelection -GameProfile $r.Profile -Topology $State.Topo
        if($sel.Error){ $r.Problems=@($sel.Error) }
    }
    if(@($State.Profiles | Where-Object { $_.Name -ieq $r.Profile.Name }).Count -and -not ($State.Profiles[$State.Index].Name -ieq $r.Profile.Name)){ $r.Problems=@($r.Problems)+@(('Another profile is already called "{0}".' -f $r.Profile.Name)) }
    if(@($r.Problems).Count){ if(-not $Quiet){ $State.Ui.Problem.Text=(@($r.Problems) -join ' ') }; return $false }
    $State.Profiles[$State.Index]=$r.Profile
    $State.Ui.Problem.Text=''
    $item=$State.Ui.ProfileList.Items[$State.Index]
    try{ $item.Children[0].Text=[string]$r.Profile.Name; $item.Children[1].Text=('{0}{1}' -f $(if($r.Profile.Enabled){''}else{'off  ·  '}),(@($r.Profile.Programs) -join ', ')) }catch{}
    return $true
}

function Save-YumGameCpuAll {
    param($State)
    if(-not (Save-YumGameCpuEditor -State $State)){ return $false }
    $err=Save-YumGameCpuProfiles -Profiles @($State.Profiles.ToArray())
    if($err){ $State.Ui.Problem.Text=$err; return $false }
    $State.Saved=(ConvertTo-Json -InputObject @($State.Profiles.ToArray()) -Depth 6 -Compress)
    $State.Ui.Problem.Text='Saved. A running game gets the new settings within a few seconds; the old ones are put back first.'
    return $true
}
