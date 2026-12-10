#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.4 (GitHub #12): the "Play with YUMRAM" window (UI\Xaml\GameLaunches.xaml). Engine: Core\GameLaunch.ps1.

function Show-YumGameLaunches {
    try{
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\GameLaunches.xaml')
        $w=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    }catch{ Write-YumLogException -Context 'Play with YUMRAM window failed' -Exception $_.Exception; Show-YumMessage -Message 'The Play with YUMRAM window could not be opened. Details are in the log.' -Icon Warning; return }
    $ui=@{}
    foreach($n in 'GameList','AddGame','RemoveGame','Editor','Empty','GameName','GameTarget','BrowseTarget','TargetHelp','GameArgs','GameExe','GamePrepare','Play','Shortcut','Problem','Save','Close'){ $ui[$n]=$w.FindName($n) }
    $s=@{ Window=$w; Ui=$ui; Games=(New-Object System.Collections.ArrayList); Index=-1; Loading=$false; Saved='' }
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
        $base=[IO.Path]::GetFileNameWithoutExtension($file) -replace '["\\/:*?<>|]',''; if(-not $base){ $base='Game' }; if($base.Length -gt 50){ $base=$base.Substring(0,50) }
        $name=$base; $i=2; while(@($st.Games | Where-Object { $_.Name -ieq $name }).Count){ $name=('{0} {1}' -f $base,$i); $i++ }
        $g=ConvertTo-YumGameLaunch ([pscustomobject]@{Name=$name;Target=$file;Prepare=$true})
        [void]$st.Games.Add($g); Update-YumGameLaunchList -State $st -Select ($st.Games.Count-1)
        $chk=Test-YumGameLaunchTarget -Target $file; $st.Ui.Problem.Text=$(if($chk.Ok){''}else{$chk.Reason})
    })
    $ui.RemoveGame.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if($st.Index -lt 0){ return }
        $st.Games.RemoveAt($st.Index); $st.Index=-1
        Update-YumGameLaunchList -State $st -Select ([math]::Min(0,$st.Games.Count-1))
        [void](Save-YumGameLaunchAll -State $st)
    })
    $ui.BrowseTarget.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; $file=Select-YumGameLaunchFile -Owner $st.Window; if(-not $file){ return }
        $st.Ui.GameTarget.Text=$file
        if($file -match '\.exe$'){ $st.Ui.GameExe.Text=[IO.Path]::GetFileName($file) }
    })
    $ui.GameTarget.Add_LostFocus({ param($sender,$e) $st=$sender.Tag.Tag; $chk=Test-YumGameLaunchTarget -Target $sender.Text; $st.Ui.Problem.Text=$(if($chk.Ok -or -not $sender.Text){''}else{$chk.Reason}) })
    $ui.Save.Add_Click({ param($sender,$e) $st=$sender.Tag.Tag; [void](Save-YumGameLaunchAll -State $st) })
    $ui.Play.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameLaunchAll -State $st)){ return }
        $r=Start-YumPreparedGame -Game $st.Games[$st.Index]
        $st.Ui.Problem.Text=$(if($r.Started){''}else{[string]$r.Text})
        if($r.Started){ $st.Window.Close() }
    })
    $ui.Shortcut.Add_Click({ param($sender,$e)
        $st=$sender.Tag.Tag; if(-not (Save-YumGameLaunchAll -State $st)){ return }
        try{ $l=New-YumGameShortcut -Game $st.Games[$st.Index]; $st.Ui.Problem.Text=''; try{ Show-YumToast -Text ('Shortcut on your desktop: {0}' -f [IO.Path]::GetFileNameWithoutExtension($l)) }catch{} }
        catch{ $st.Ui.Problem.Text=('The shortcut could not be made: {0}' -f $_.Exception.Message) }
    })
    $ui.Close.Add_Click({ param($sender,$e) $sender.Tag.Close() })
    $w.Add_Closing({ param($sender,$e)
        $st=$sender.Tag; if($st['Closing']){ return }
        $cur=$null; try{ if(Save-YumGameLaunchEditor -State $st -Quiet){ $cur=(ConvertTo-Json -InputObject @($st.Games.ToArray()) -Depth 4 -Compress) } }catch{}
        if($null -ne $cur -and $cur -ne $st.Saved){
            $a=[System.Windows.MessageBox]::Show($sender,'Save your changes to Play with YUMRAM?','YUMRAM',[System.Windows.MessageBoxButton]::YesNoCancel,[System.Windows.MessageBoxImage]::Question)
            if($a -eq [System.Windows.MessageBoxResult]::Cancel){ $e.Cancel=$true; return }
            if($a -eq [System.Windows.MessageBoxResult]::Yes -and -not (Save-YumGameLaunchAll -State $st)){ $e.Cancel=$true; return }
        }
        $st['Closing']=$true
    })
    Update-YumGameLaunchList -State $s -Select $(if($s.Games.Count){0}else{-1})
    [void]$w.ShowDialog()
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

function Save-YumGameLaunchEditor {
    # Editor -> list. $false (and the reason shown) when the entry is not usable yet.
    param($State,[switch]$Quiet)
    if($State.Index -lt 0 -or $State.Index -ge $State.Games.Count){ return $true }
    try{
        $g=ConvertTo-YumGameLaunch ([pscustomobject]@{Name=$State.Ui.GameName.Text;Target=$State.Ui.GameTarget.Text;Arguments=$State.Ui.GameArgs.Text;GameExe=$State.Ui.GameExe.Text;Prepare=[bool]$State.Ui.GamePrepare.IsChecked})
        for($i=0;$i -lt $State.Games.Count;$i++){ if($i -ne $State.Index -and $State.Games[$i].Name -ieq $g.Name){ throw 'Another game already has this name.' } }
        $State.Games[$State.Index]=$g
        if([string]$State.Ui.GameList.Items[$State.Index] -ne $g.Name){ $State.Loading=$true; try{ $State.Ui.GameList.Items[$State.Index]=$g.Name; $State.Ui.GameList.SelectedIndex=$State.Index }finally{ $State.Loading=$false } }
        return $true
    }catch{ if(-not $Quiet){ $State.Ui.Problem.Text=$_.Exception.Message }; return $false }
}

function Save-YumGameLaunchAll {
    param($State)
    if(-not (Save-YumGameLaunchEditor -State $State)){ return $false }
    if($State.Index -ge 0){ $chk=Test-YumGameLaunchTarget -Target $State.Games[$State.Index].Target; if(-not $chk.Ok){ $State.Ui.Problem.Text=$chk.Reason; return $false } }
    try{ Save-YumGameLaunches -Games @($State.Games.ToArray()); $State.Saved=(ConvertTo-Json -InputObject @($State.Games.ToArray()) -Depth 4 -Compress); $State.Ui.Problem.Text=''; return $true }
    catch{ $State.Ui.Problem.Text=$_.Exception.Message; return $false }
}
