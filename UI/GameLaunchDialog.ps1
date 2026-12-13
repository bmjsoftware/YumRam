#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #12): the "Play with YUMRAM" window (UI\Xaml\GameLaunches.xaml). Engine: Core\GameLaunch.ps1.

function Show-YumGameLaunches {
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\GameLaunches.xaml')
        $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    }catch{ Write-YumLogException -Context 'Play with YUMRAM window failed' -Exception $_.Exception; [void](Show-YumProblem -Heading 'The Play with YUMRAM window couldn''t open.' -ErrorInfo $_ -Context 'Play with YUMRAM window' -ActionText 'Try again' -OnAction { Show-YumGameLaunches }); return }   # 5.28.8: Try again and Copy details instead of a pointer to the log
    $ui=@{}
    foreach($n in 'GameList','AddGame','RemoveGame','Editor','Empty','GameName','GameTarget','BrowseTarget','TargetHelp','GameArgs','GameExe','GamePrepare','Play','Shortcut','Problem','Save','Close'){ $ui[$n]=$w.FindName($n) }
    $s=@{ Window=$w; Ui=$ui; Games=(New-Object System.Collections.ArrayList); Index=-1; Loading=$false; Saved=''; RenameFrom=@{} }
    foreach($g in @(Get-YumGameLaunches)){ [void]$s.Games.Add($g) }
    $s.Saved=(ConvertTo-Json -InputObject @($s.Games.ToArray()) -Depth 4 -Compress)
    $w.Tag=$s
    foreach($k in $ui.Keys){ if($ui[$k] -is [System.Windows.FrameworkElement]){ $ui[$k].Tag=$w } }
    try{ if($null -ne $script:Yum.Window -and $script:Yum.Window.IsVisible){ $w.Owner=$script:Yum.Window } }catch{}

    $ui.GameList.Add_SelectionChanged({ param($sender,$e)
        $st=$sender.Tag.Tag; if($st.Loading){ return }
        if(-not (Save-YumGameLaunchEditor -State $st)){ $st.Loading=$true; $sender.SelectedIndex=$st.Index; $st.Loading=$false; return }
        Show-YumGameLaunchInEditor -State $st -Index $sender.SelectedIndex
    })
    $ui.AddGame.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameLaunchEditor -State $st)){ return }
        $file=Select-YumGameLaunchFile -Owner $st.Window; if(-not $file){ return }
        $found=Get-YumGameLaunchSteamDetails -Target $file   # 5.28.8: a Steam game gets its own name and its real program
        $base=$(if($found.Name){ $found.Name }else{ [IO.Path]::GetFileNameWithoutExtension($file) }) -replace '["\\/:*?<>|\r\n]',''; $base=$base.Trim(); if(-not $base){ $base='Game' }; if($base.Length -gt 50){ $base=$base.Substring(0,50).Trim() }
        $name=$base; $i=2; while(@($st.Games | Where-Object { $_.Name -ieq $name }).Count){ $name=('{0} {1}' -f $base,$i); $i++ }
        $g=ConvertTo-YumGameLaunch ([pscustomobject]@{Name=$name;Target=$file;GameExe=$found.Exe;Prepare=$true})
        [void]$st.Games.Add($g); Update-YumGameLaunchList -State $st -Select ($st.Games.Count-1)
        $chk=Test-YumGameLaunchTarget -Target $file
        if(-not $chk.Ok){ Set-YumGameLaunchNote -State $st -Text $chk.Reason } elseif($found.Note){ Set-YumGameLaunchNote -State $st -Ok -Text $found.Note } else { Set-YumGameLaunchNote -State $st -Text '' }
    })
    $ui.RemoveGame.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if($st.Index -lt 0){ return }
        $gameGone=$st.Games[$st.Index]; $gone=[string]$gameGone.Name
        # 5.28.8 (QA): Remove asks first - it also takes the game's YUMRAM shortcut away.
        $q=[System.Windows.MessageBox]::Show($st.Window,('Remove "{0}" from Play with YUMRAM? Its desktop shortcut goes back to starting the game normally. The game itself is not touched.' -f $gone),'YUMRAM',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question)
        if($q -ne [System.Windows.MessageBoxResult]::Yes){ return }
        # GitHub #50: renamed but not saved yet - its shortcut still carries the saved name.
        $was=$gone; foreach($k in @($st.RenameFrom.Keys)){ if($k -ceq $gone){ $was=[string]$st.RenameFrom[$k]; $st.RenameFrom.Remove($k) } }
        $st.Games.RemoveAt($st.Index); $st.Index=-1
        try{ [void](Restore-YumGameDesktopShortcut -Name $was -Game $gameGone) }catch{ Write-YumLogException -Context 'Game shortcut restore failed' -Exception $_.Exception }   # 5.28.7
        Update-YumGameLaunchList -State $st -Select ([math]::Min(0,$st.Games.Count-1))
        [void](Save-YumGameLaunchAll -State $st)
    })
    $ui.BrowseTarget.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; $file=Select-YumGameLaunchFile -Owner $st.Window; if(-not $file){ return }
        $st.Ui.GameTarget.Text=$file
        $found=Get-YumGameLaunchSteamDetails -Target $file
        if($found.Exe){ $st.Ui.GameExe.Text=$found.Exe } elseif($file -match '\.exe$'){ $st.Ui.GameExe.Text=[IO.Path]::GetFileName($file) }
        if($found.Note){ Set-YumGameLaunchNote -State $st -Ok -Text $found.Note }
    })
    $ui.GameTarget.Add_LostFocus({ param($sender,$e) $st=$sender.Tag.Tag; $chk=Test-YumGameLaunchTarget -Target $sender.Text; Set-YumGameLaunchNote -State $st -Text $(if($chk.Ok -or -not $sender.Text){''}else{$chk.Reason}) })
    # 5.28.7: Save used to save without a sign, so it looked like nothing happened. It now saves and closes (the
    # list is kept); a problem keeps the window open and says what is wrong.
    $ui.Save.Add_Click({ param($sender,$e) $st=$sender.Tag.Tag; if(Save-YumGameLaunchAll -State $st){ try{ Show-YumToast -Text 'Play with YUMRAM: saved.' }catch{}; $st.Window.Close() } })
    $ui.Play.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameLaunchAll -State $st)){ return }
        $r=Start-YumPreparedGame -Game $st.Games[$st.Index]
        Set-YumGameLaunchNote -State $st -Text $(if($r.Started){''}else{[string]$r.Text})
        if($r.Started){ $st.Window.Close() }
    })
    $ui.Shortcut.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameLaunchAll -State $st)){ return }
        try{
            $r=New-YumGameShortcut -Game $st.Games[$st.Index]; $nm=[IO.Path]::GetFileNameWithoutExtension([string]$r.Path)
            if($r.NewTarget){ $st.Games[$st.Index].Target=[string]$r.NewTarget; $st.Loading=$true; try{ $st.Ui.GameTarget.Text=[string]$r.NewTarget }finally{ $st.Loading=$false }; [void](Save-YumGameLaunchAll -State $st) }
            Set-YumGameLaunchNote -State $st -Ok -Text $(if($r.Replaced){ 'Done - "{0}" on your desktop now starts the game through YUMRAM. Same name and picture; the original is kept and comes back if you remove the game here.' -f $nm }else{ 'Done - "{0}" is on your desktop.' -f $nm })
        }
        catch{ Set-YumGameLaunchNote -State $st -Text ('The shortcut could not be made: {0}' -f $_.Exception.Message) }
    })
    $ui.Close.Add_Click({ param($sender,$e) $sender.Tag.Close() })
    $w.Add_Closing({ param($sender,$e)
        $st=$sender.Tag; if($st['Closing']){ return }
        $cur=$null; $bad=$false; try{ if(Save-YumGameLaunchEditor -State $st){ $cur=(ConvertTo-Json -InputObject @($st.Games.ToArray()) -Depth 4 -Compress) }else{ $bad=$true } }catch{ $bad=$true }
        # 5.28.8 (QA): an entry with a problem cannot be saved - closing used to drop every unsaved change without a word.
        if($bad){
            $a=[System.Windows.MessageBox]::Show($sender,'A game here has a problem (the note in the window says what), so your changes cannot be saved yet. Close anyway and lose the unsaved changes?','YUMRAM',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
            if($a -ne [System.Windows.MessageBoxResult]::Yes){ $e.Cancel=$true; return }
        }
        elseif($null -ne $cur -and $cur -ne $st.Saved){
            $a=[System.Windows.MessageBox]::Show($sender,'Save your changes to Play with YUMRAM?','YUMRAM',[System.Windows.MessageBoxButton]::YesNoCancel,[System.Windows.MessageBoxImage]::Question)
            if($a -eq [System.Windows.MessageBoxResult]::Cancel){ $e.Cancel=$true; return }
            if($a -eq [System.Windows.MessageBoxResult]::Yes -and -not (Save-YumGameLaunchAll -State $st)){ $e.Cancel=$true; return }
        }
        $st['Closing']=$true
    })
    Update-YumGameLaunchList -State $s -Select $(if($s.Games.Count){0}else{-1})
    [void]$w.ShowDialog()
}

function Get-YumGameLaunchSteamDetails {
    # 5.28.8: a Steam game picked by its desktop shortcut, its steam:// link or its program: the game's own name, the
    # program that really runs (so preparing memory leaves it alone), and a line saying what was found.
    param([string]$Target)
    $out=@{Name='';Exe='';Note=''}
    try{
        $sh=New-Object -ComObject WScript.Shell
        try{ $sg=Get-YumSteamGameForTarget -Target $Target -Shell $sh }finally{ try{ [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }catch{} }
        if($null -eq $sg){ return $out }
        $out.Name=[string]$sg.Name
        if($sg.Folder){ $out.Exe=Find-YumGameMainExe -Folder $sg.Folder }
        $label=$(if($out.Name){ $out.Name }else{ 'this game' })
        $out.Note=$(if($out.Exe){ 'Found {0} in your Steam library - it runs as {1}.' -f $label,$out.Exe }elseif($sg.Folder){ 'Found {0} in your Steam library.' -f $label }else{ 'A Steam game that is not installed here (or is on a drive that is not plugged in).' })
    }catch{ try{ Write-YumLogException -Context 'Play with YUMRAM: Steam game lookup failed' -Exception $_.Exception }catch{} }
    return $out
}

function Select-YumGameLaunchFile {
    param($Owner)
    $d=New-Object Microsoft.Win32.OpenFileDialog
    $d.Title='Pick the game (its program or the shortcut you start it with)'
    $d.Filter='Games and shortcuts (*.exe;*.lnk;*.url)|*.exe;*.lnk;*.url|All files (*.*)|*.*'
    $d.DereferenceLinks=$false
    try{ $d.InitialDirectory=[Environment]::GetFolderPath('Desktop') }catch{}
    if($d.ShowDialog($Owner)){ return [string]$d.FileName }
    return ''
}

function Update-YumGameLaunchList {
    param($State,[int]$Select=-1)
    $State.Loading=$true
    try{
        $State.Ui.GameList.Items.Clear()
        foreach($g in $State.Games){ [void]$State.Ui.GameList.Items.Add([string]$g.Name) }
        Set-YumFirstStepButton -Button $State.Ui.AddGame -Empty (@($State.Games).Count -eq 0)   # 5.28.8 (group 7): filled while the list is empty
        $State.Ui.GameList.SelectedIndex=$Select
    } finally { $State.Loading=$false }
    Show-YumGameLaunchInEditor -State $State -Index $Select
}

function Show-YumGameLaunchInEditor {
    param($State,[int]$Index)
    $State.Index=$Index
    $has=($Index -ge 0 -and $Index -lt $State.Games.Count)
    $State.Ui.Editor.Visibility=$(if($has){'Visible'}else{'Collapsed'}); $State.Ui.Empty.Visibility=$(if($has){'Collapsed'}else{'Visible'})
    $State.Ui.RemoveGame.IsEnabled=$has
    if(-not $has){ return }
    $g=$State.Games[$Index]
    $State.Loading=$true
    try{
        $State.Ui.GameName.Text=[string]$g.Name; $State.Ui.GameTarget.Text=[string]$g.Target; $State.Ui.GameArgs.Text=[string]$g.Arguments
        $State.Ui.GameExe.Text=[string]$g.GameExe; $State.Ui.GamePrepare.IsChecked=[bool]$g.Prepare
    } finally { $State.Loading=$false }
}

function Set-YumGameLaunchNote {
    # 5.28.7: the line next to Save - green when something worked, orange for a problem.
    param($State,[string]$Text,[switch]$Ok)
    $State.Ui.Problem.Text=$Text
    try{ $State.Ui.Problem.Foreground=$State.Ui.Problem.TryFindResource($(if($Ok){'Success'}else{'Warning'})) }catch{}
}

function Save-YumGameLaunchEditor {
    # Editor -> list. $false (and the reason shown) when the entry is not usable yet.
    param($State,[switch]$Quiet)
    if($State.Index -lt 0 -or $State.Index -ge $State.Games.Count){ return $true }
    try{
        $g=ConvertTo-YumGameLaunch ([pscustomobject]@{Name=$State.Ui.GameName.Text;Target=$State.Ui.GameTarget.Text;Arguments=$State.Ui.GameArgs.Text;GameExe=$State.Ui.GameExe.Text;Prepare=[bool]$State.Ui.GamePrepare.IsChecked})
        for($i=0;$i -lt $State.Games.Count;$i++){ if($i -ne $State.Index -and $State.Games[$i].Name -ieq $g.Name){ throw 'Another game already has this name.' } }
        # GitHub #50: remember a rename (new name -> name it was saved with); Save-YumGameLaunchAll moves its shortcut along.
        $old=[string]$State.Games[$State.Index].Name
        if($old -cne [string]$g.Name){
            $orig=$old; foreach($k in @($State.RenameFrom.Keys)){ if($k -ceq $old){ $orig=[string]$State.RenameFrom[$k]; $State.RenameFrom.Remove($k) } }
            if($orig -cne [string]$g.Name){ $State.RenameFrom[[string]$g.Name]=$orig }
        }
        $State.Games[$State.Index]=$g
        if([string]$State.Ui.GameList.Items[$State.Index] -ne $g.Name){ $State.Loading=$true; try{ $State.Ui.GameList.Items[$State.Index]=$g.Name; $State.Ui.GameList.SelectedIndex=$State.Index }finally{ $State.Loading=$false } }
        return $true
    }catch{ if(-not $Quiet){ Set-YumGameLaunchNote -State $State -Text $_.Exception.Message }; return $false }
}

function Save-YumGameLaunchAll {
    param($State)
    if(-not (Save-YumGameLaunchEditor -State $State)){ return $false }
    if($State.Index -ge 0){ $chk=Test-YumGameLaunchTarget -Target $State.Games[$State.Index].Target; if(-not $chk.Ok){ Set-YumGameLaunchNote -State $State -Text $chk.Reason; return $false } }
    try{
        Save-YumGameLaunches -Games @($State.Games.ToArray()); $State.Saved=(ConvertTo-Json -InputObject @($State.Games.ToArray()) -Depth 4 -Compress); Set-YumGameLaunchNote -State $State -Text ''
        foreach($k in @($State.RenameFrom.Keys)){ try{ [void](Rename-YumGamePlayShortcut -OldName ([string]$State.RenameFrom[$k]) -NewName ([string]$k)) }catch{ Write-YumLogException -Context 'Game shortcut rename failed' -Exception $_.Exception } }
        $State.RenameFrom.Clear()
        return $true
    }
    catch{ Set-YumGameLaunchNote -State $State -Text $_.Exception.Message; return $false }
}
