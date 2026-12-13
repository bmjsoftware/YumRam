#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.28.8 (CEO group 6): What's using this drive. A full D: (games, downloads) gained little from Disk cleanup, whose junk
# is mostly on C:, and the advice pointed at a view YUMRAM did not have. This window measures a drive or folder itself
# (Get-YumDiskUsage, Core\DiskCleanup.ps1) in a background runspace: biggest folders first, the biggest files, double-click
# to go inside, Up to come back. It only looks - moving or deleting happens in File Explorer, opened at the right place.

function Get-YumDiskUsageDriveChoices {
    # Every local drive with a letter (fixed and USB), Windows drive first, as "D:  Games  (120 GB free of 1,000 GB)".
    $out=@()
    foreach($d in @(Get-YumLocalDrives -Removable)){
        $out+=[pscustomobject]@{Root=([string]$d.Letter).TrimEnd('\')+'\';Text=('{0}{1}  ({2:N0} GB free of {3:N0} GB)' -f $d.Letter,$(if([string]$d.Label){'  '+[string]$d.Label}else{''}),([double]$d.Free/1GB),([double]$d.Total/1GB))}
    }
    return $out
}

function Get-YumDiskUsageSummary {
    # The footer line for a finished (or stopped) measurement. Plain words; nothing about access tokens or errors.
    param($Usage)
    if($null -eq $Usage){ return '' }
    $s=('{0} in {1:N0} files, measured in {2:N0} s.' -f (Format-YumBytes ([long]$Usage.Bytes)),[long]$Usage.Files,[math]::Max(1,[double]$Usage.Seconds))
    if([bool]$Usage.Cancelled){ $s='Stopped - the sizes so far: '+$s+' Press Check again to measure all of it.' }
    if([long]$Usage.Denied -gt 0){ $s+=(' {0:N0} folder{1} could not be opened (Windows keeps {2} private), so the real total can be a little higher.' -f [long]$Usage.Denied,$(if([long]$Usage.Denied -eq 1){''}else{'s'}),$(if([long]$Usage.Denied -eq 1){'it'}else{'them'})) }
    return $s
}

function Get-YumDiskUsageParent {
    # The folder above $Path, or '' at a drive's top.
    param([string]$Path)
    $t=([string]$Path).TrimEnd('\'); if($t.Length -le 2){ return '' }
    try{ $p=[IO.Directory]::GetParent($t); if($null -ne $p){ return $p.FullName } }catch{}
    return ''
}

function Start-YumDiskUsageMeasure {
    param([hashtable]$State,[string]$Path)
    Stop-YumDiskUsageMeasure -State $State
    # 5.28.8 (QA): a measurement that is replaced is set aside and freed once it has stopped (Update-YumDiskUsageTick),
    # not left with its runspace until YUMRAM exits.
    if($null -ne $State['Job']){ if($null -eq $State['Old']){ $State.Old=New-Object System.Collections.ArrayList }; [void]$State.Old.Add($State.Job); $State.Job=$null }
    $ui=$State.Ui; $State.Path=$Path
    $ui.Where.Text=$Path; $ui.Where.ToolTip=$Path
    $ui.Up.IsEnabled=[bool](Get-YumDiskUsageParent -Path $Path)
    $ui.Folders.ItemsSource=$null; $ui.Files.ItemsSource=$null
    $ui.Empty.Text=('Measuring {0} …' -f $Path); $ui.Empty.Visibility='Visible'
    $ui.Stop.Visibility='Visible'; $ui.Rescan.IsEnabled=$false
    Initialize-YumDiskWalkType
    $prog=New-Object 'YumDiskWalk+Progress'
    $ps=[powershell]::Create()
    [void]$ps.AddScript({ param([string]$Root,[string]$Path,$Progress)
        try{ [void][YumRamBackground]::Enter() }catch{}
        foreach($m in 'Core\TypeCache.ps1','Core\DiskCleanup.ps1'){ . (Join-Path $Root $m) }
        Get-YumDiskUsage -Path $Path -TopFiles 40 -Progress $Progress
    }.ToString()).AddArgument([string]$script:Yum.Root).AddArgument($Path).AddArgument($prog)
    $State.Job=@{Ps=$ps;Handle=$ps.BeginInvoke();Progress=$prog;Path=$Path;Started=Get-Date}
    if($null -eq $State.Timer){
        $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(400); $t.Tag=$State; $State.Timer=$t
        $t.Add_Tick({param($s,$e) try{ Update-YumDiskUsageTick -State $s.Tag }catch{ $s.Stop(); try{ Write-YumLogException -Context 'What''s using this drive' -Exception $_.Exception }catch{} } })
    }
    $State.Timer.Start()
}

function Update-YumDiskUsageTick {
    param([hashtable]$State)
    $j=$State.Job; $ui=$State.Ui
    $old=$State['Old']
    if($null -ne $old){ foreach($o in @($old)){ if($o.Handle.IsCompleted){ try{ [void]$o.Ps.EndInvoke($o.Handle) }catch{}; try{ $o.Ps.Dispose() }catch{}; [void]$old.Remove($o) } } }
    if($null -eq $j){ if($null -eq $old -or $old.Count -eq 0){ $State.Timer.Stop() }; return }
    $p=$j.Progress
    if(-not $j.Handle.IsCompleted){
        $ui.Details.Text=('Measuring… {0:N0} files, {1} so far{2}' -f [long]$p.Files,(Format-YumBytes ([long]$p.Bytes)),$(if([string]$p.Current){'  •  '+[IO.Path]::GetFileName(([string]$p.Current).TrimEnd('\'))}else{''}))
        return
    }
    $State.Job=$null; if($null -eq $old -or $old.Count -eq 0){ $State.Timer.Stop() }
    $u=$null; $failed=$false
    try{ $u=@($j.Ps.EndInvoke($j.Handle) | Where-Object { $null -ne $_ }) | Select-Object -Last 1 }catch{ $failed=$true; try{ Write-YumLogException -Context 'What''s using this drive' -Exception $_.Exception }catch{} }
    try{ $j.Ps.Dispose() }catch{}
    $ui.Stop.Visibility='Collapsed'; $ui.Rescan.IsEnabled=$true
    if($j.Path -ne $State.Path){ return }   # a newer measurement replaced this one
    if($failed -or $null -eq $u){
        $ui.Empty.Text='YUMRAM could not measure this folder this time. Press Check again to try again.'; $ui.Empty.Visibility='Visible'; $ui.Details.Text=''
        return
    }
    $State.Last=$u
    $rows=@($u.Folders | Where-Object { [long]$_.Bytes -gt 0 -or [bool]$_.IsFolder })
    $ui.Folders.ItemsSource=$rows; $ui.Files.ItemsSource=@($u.TopFiles)
    $ui.Empty.Text=$(if([long]$u.Denied -gt 0 -and -not $rows.Count){'Windows did not let YUMRAM look inside this folder.'}else{'This folder is empty.'})
    $ui.Empty.Visibility=$(if($rows.Count){'Collapsed'}else{'Visible'})
    $ui.Details.Text=Get-YumDiskUsageSummary -Usage $u
}

function Stop-YumDiskUsageMeasure {
    # Asks the walk to stop (it ends between files) - the window keeps what was measured so far.
    param([hashtable]$State)
    try{ $j=$State['Job']; if($null -ne $j){ $j.Progress.Cancel=$true } }catch{}
}

function Get-YumDiskUsageExplorerTarget {
    # What "Open in File Explorer" opens: the selected folder, else the selected file's folder (with it selected),
    # else the folder being looked at.
    param([hashtable]$State)
    $ui=$State.Ui
    $f=$ui.Folders.SelectedItem
    # 5.28.8: a folder Windows keeps private is not opened (File Explorer would offer to change its permissions).
    if($null -ne $f -and [bool]$f.IsFolder -and -not [bool]$f.Private -and [IO.Directory]::Exists([string]$f.Path)){ return @{Args=('"{0}"' -f $f.Path)} }
    $x=$ui.Files.SelectedItem
    if($null -ne $x -and [IO.File]::Exists([string]$x.Path)){ return @{Args=('/select,"{0}"' -f $x.Path)} }
    if([IO.Directory]::Exists([string]$State.Path)){ return @{Args=('"{0}"' -f $State.Path)} }
    return $null
}

function Show-YumDiskUsage {
    # Opens the window on a drive root ("D:\") or a folder.
    param([string]$Path='')
    try{
        if(-not $Path){ $Path=([string]$env:SystemDrive).TrimEnd('\')+'\' }
        if($Path -match '^[A-Za-z]:$'){ $Path+='\' }
        [xml]$xaml=Read-YumXamlText -Path (Join-Path $script:Yum.Root 'UI\Xaml\DiskUsage.xaml')
        $window=[Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
        $ui=@{}; foreach($n in 'Heading','Drive','Rescan','Up','Where','Folders','Empty','Files','Close','Explorer','Stop','Details'){ $ui[$n]=$window.FindName($n); if($null -eq $ui[$n]){ throw "What's using this drive window: $n is missing." } }
        $state=@{Window=$window;Ui=$ui;Job=$null;Timer=$null;Path='';Last=$null;Loading=$true}
        foreach($n in @($ui.Keys)){ try{ $ui[$n].Tag=$state }catch{} }
        $choices=@(Get-YumDiskUsageDriveChoices)
        $ui.Drive.DisplayMemberPath='Text'; $ui.Drive.ItemsSource=$choices
        $root=[IO.Path]::GetPathRoot($Path)
        $pick=$choices | Where-Object { $_.Root -ieq $root } | Select-Object -First 1
        if($pick){ $ui.Drive.SelectedItem=$pick }
        $ui.Heading.Text=('What''s using {0}' -f $(if($Path.TrimEnd('\').Length -le 2){$Path.TrimEnd('\')}else{[IO.Path]::GetFileName($Path.TrimEnd('\'))}))
        $state.Loading=$false
        $ui.Drive.Add_SelectionChanged({param($s,$e) $st=$s.Tag; if($st.Loading){ return }; $c=$s.SelectedItem; if($c){ $st.Ui.Heading.Text=('What''s using {0}' -f ([string]$c.Root).TrimEnd('\')); Start-YumDiskUsageMeasure -State $st -Path ([string]$c.Root) } })
        $ui.Rescan.Add_Click({param($s,$e) $st=$s.Tag; if($st.Path){ Start-YumDiskUsageMeasure -State $st -Path $st.Path } })
        $ui.Stop.Add_Click({param($s,$e) Stop-YumDiskUsageMeasure -State $s.Tag; $s.Tag.Ui.Details.Text='Stopping…' })
        $ui.Up.Add_Click({param($s,$e) $st=$s.Tag; $up=Get-YumDiskUsageParent -Path $st.Path; if($up){ Start-YumDiskUsageMeasure -State $st -Path $up } })
        $ui.Folders.Add_MouseDoubleClick({param($s,$e) $st=$s.Tag; $r=$s.SelectedItem; if($r -and [bool]$r.IsFolder -and -not [bool]$r.Private -and [IO.Directory]::Exists([string]$r.Path)){ Start-YumDiskUsageMeasure -State $st -Path ([string]$r.Path) } })
        $ui.Folders.Add_KeyDown({param($s,$e) if($e.Key -eq 'Return'){ $st=$s.Tag; $r=$s.SelectedItem; if($r -and [bool]$r.IsFolder -and -not [bool]$r.Private -and [IO.Directory]::Exists([string]$r.Path)){ $e.Handled=$true; Start-YumDiskUsageMeasure -State $st -Path ([string]$r.Path) } } elseif($e.Key -eq 'Back'){ $e.Handled=$true; $st=$s.Tag; $up=Get-YumDiskUsageParent -Path $st.Path; if($up){ Start-YumDiskUsageMeasure -State $st -Path $up } } })
        $ui.Explorer.Add_Click({param($s,$e) $t=Get-YumDiskUsageExplorerTarget -State $s.Tag; if($t){ Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList $t.Args } })
        $ui.Close.Add_Click({param($s,$e) $s.Tag.Window.Close() })
        $window.Add_KeyDown({param($s,$e) if($e.Key -eq 'Escape'){ $s.Close() } })
        $window.Tag=$state
        $window.Add_Closed({param($s,$e) $st=$s.Tag; try{ Stop-YumDiskUsageMeasure -State $st; if($null -ne $st.Job){ if($null -eq $st['Old']){ $st.Old=New-Object System.Collections.ArrayList }; [void]$st.Old.Add($st.Job); $st.Job=$null }; if($st.Timer -and $st.Old -and $st.Old.Count){ $st.Timer.Start() }elseif($st.Timer){ $st.Timer.Stop() } }catch{} })   # the timer frees a stopped walk after the window is gone
        $state.First=$Path
        $window.Add_ContentRendered({param($s,$e) $st=$s.Tag; try{ Start-YumDiskUsageMeasure -State $st -Path ([string]$st.First) }catch{ Write-YumLogException -Context 'What''s using this drive' -Exception $_.Exception } })
        $window.Owner=$script:Yum.Window
        [void]$window.ShowDialog()
    }catch{ Write-YumLogException -Context 'What''s using this drive window failed' -Exception $_.Exception; Show-YumMessage -Message ("This window could not be opened.`n`n{0}" -f $_.Exception.Message) -Title 'YUMRAM - What''s using this drive' }
}
