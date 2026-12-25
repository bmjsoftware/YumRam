#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.27.9 (user: "upgrade our antivirus to professional grade that one would buy but there getting it for free"): the
# ransomware guard (Core\RansomGuard.cs) - hidden decoy files in Documents, Desktop and Pictures. A program that locks
# them is paused straight away and you choose: end it and quarantine it, or let it carry on. On by default; one switch on
# the Security page turns it off (the decoys are removed then, and when YUMRAM is uninstalled).
# 5.28.4 (GitHub #18): fail-safe - lost changes are shown per folder and recovered; only a program Windows says holds the
# file is paused, tied to its start time.
# 5.28.8 (QA/CEO): a paused program stays paused until you decide - End, or let it carry on. It no longer carries on by
# itself after 2 minutes, nor when YUMRAM closes or crashes: the pause is kept in ransom-paused.txt and the next start asks
# again (even with the guard switched off).

$script:YumRansomGuard=$null

function Get-YumRansomGuardFolders {
    $out=New-Object System.Collections.Generic.List[string]
    foreach($sf in 'MyDocuments','Desktop','MyPictures'){
        try{ $p=[Environment]::GetFolderPath($sf); if($p -and [IO.Directory]::Exists($p) -and -not $out.Contains($p)){ $out.Add($p) } }catch{}
    }
    return $out.ToArray()
}

function Initialize-YumRansomGuardType {
    if(-not ('YumScan.RansomGuard' -as [type])){
        Add-YumCompiledType -TypeName 'YumScan.RansomGuard' -Source ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'RansomGuard.cs')))
    }
    try{ [YumScan.RansomGuard]::LeaseFile=(Get-YumRansomPausedFile) }catch{}
}

function Get-YumRansomPausedFile { return (Join-Path $script:Yum.ConfigDirectory 'ransom-paused.txt') }

function Add-YumRansomPending {
    # 5.28.8: questions still to ask (programs still paused), kept here when they cannot be asked straight away.
    param($Incident)
    if($null -eq $Incident){ return }
    if($null -eq $script:Yum['RansomPending']){ $script:Yum['RansomPending']=New-Object System.Collections.Generic.List[object] }
    foreach($x in $script:Yum['RansomPending']){ if([int]$x.Pid -eq [int]$Incident.Pid -and [long]$x.StartTime -eq [long]$Incident.StartTime -and [int]$Incident.Pid -ne 0){ return } }
    # Of alarms without a known program only the newest per suspect is asked about (each one is in the log).
    if([int]$Incident.Pid -eq 0){ foreach($x in $script:Yum['RansomPending'].ToArray()){ if([int]$x.Pid -eq 0 -and [string]$x.SuspectName -eq [string]$Incident.SuspectName){ [void]$script:Yum['RansomPending'].Remove($x) } } }
    $script:Yum['RansomPending'].Add($Incident)
}

function Test-YumRansomGuardOn { return ($script:Yum.Config['RansomGuard'] -ne $false) }

function Enable-YumRansomGuard {
    # 5.28.9 (TODO 170): one way to turn it on - the Security page's tick box and the "Turn on ransomware guard" button on
    # its row. Saved, then started straight away (not 20 s later); the decoy files are put back by the guard itself.
    $script:Yum.Config['RansomGuard']=$true; [void](Save-YumConfig)
    $script:Yum['RansomGuardStart']=(Get-Date).AddSeconds(-30); $script:Yum['RansomGuardTried']=$false
    Invoke-YumRansomGuardWatch
}

function Start-YumRansomGuard {
    # Returns $true when this copy of YUMRAM is guarding (another copy may already be - then it is that one's job).
    param([string[]]$Folders=@(Get-YumRansomGuardFolders),[string]$MutexName='Local\YUMRAM-RansomGuard')
    if($script:YumRansomGuard -and $script:YumRansomGuard.Running){ return $true }
    Initialize-YumRansomGuardType
    $g=New-Object YumScan.RansomGuard
    if(-not $g.Start([string[]]$Folders,$MutexName)){ $g.Dispose(); return $false }
    $script:YumRansomGuard=$g; $script:Yum['RansomGuardObject']=$g   # 5.29.3: shared, so the Security page's background work sees the real guard
    try{ Write-YumLog ('Ransomware guard on: {0} decoy files in {1}.' -f $g.Decoys.Count,($Folders -join '; ')) }catch{}
    return $true
}

function Stop-YumRansomGuard {
    param([switch]$RemoveDecoys)
    if($script:YumRansomGuard){
        # 5.28.8: an alarm not asked about yet is kept - its program stays paused and is asked about even with the guard off.
        try{ Receive-YumRansomAlarms }catch{}
        try{ $script:YumRansomGuard.Dispose() }catch{}; $script:YumRansomGuard=$null; $script:Yum['RansomGuardObject']=$null
    }
    if($RemoveDecoys){ try{ Initialize-YumRansomGuardType; [void][YumScan.RansomGuard]::RemoveDecoys([string[]]@(Get-YumRansomGuardFolders)) }catch{} }
}

function Get-YumRansomGuardStatus {
    $g=$script:YumRansomGuard; if($null -eq $g){ $g=$script:Yum['RansomGuardObject'] }
    # 5.28.4 (#18): Health is Healthy / Limited (a network folder) / Degraded (changes were missed; being watched again) / Off.
    $folders=@(); if($g){ $folders=@($g.Folders.ToArray() | ForEach-Object { [pscustomobject]@{Folder=[string]$_.Root;State=[string]$_.State;Detail=[string]$_.Detail;Lost=[int]$_.Lost} }) }
    return [pscustomobject]@{On=(Test-YumRansomGuardOn);Running=[bool]($g -and $g.Running);Health=$(if($g){[string]$g.Health}else{'Off'});Folders=$folders;Decoys=$(if($g){$g.Decoys.Count}else{0});Alarms=$(if($g){$g.IncidentCount}else{0});DecoyRestores=$(if($g){$g.DecoyRestores}else{0})}
}

function Invoke-YumRansomGuardWatch {
    # Window timer: keeps the guard running (it starts 20 s after YUMRAM, out of the way of startup) and answers alarms.
    # 5.28.8: first, programs still paused from before (YUMRAM closed or crashed, or the guard was switched off) are asked
    # about again - whether the guard is on or not. Nothing resumes them without your answer.
    if(-not [bool]$script:Yum['RansomPendingRead']){
        $script:Yum['RansomPendingRead']=$true
        try{ if([IO.File]::Exists((Get-YumRansomPausedFile))){ Initialize-YumRansomGuardType; foreach($i in @([YumScan.RansomGuard]::PendingIncidents())){ Add-YumRansomPending $i } } }catch{ try{ Write-YumLogException -Context 'Ransomware guard: reading paused programs failed' -Exception $_.Exception }catch{} }
    }
    try{ Receive-YumRansomAlarms }catch{ try{ Write-YumLogException -Context 'Ransomware guard: alarm' -Exception $_.Exception }catch{} }
    if(-not [bool]$script:Yum['RansomDialogOpen'] -and $null -ne $script:Yum['RansomPending'] -and $script:Yum['RansomPending'].Count -gt 0){
        $inc=$script:Yum['RansomPending'][0]; $script:Yum['RansomPending'].RemoveAt(0)
        Show-YumRansomIncident -Incident $inc
        return
    }
    if(-not (Test-YumRansomGuardOn)){ if($script:YumRansomGuard){ Stop-YumRansomGuard }; return }
    if(-not $script:YumRansomGuard){
        if($null -eq $script:Yum['RansomGuardStart']){ $script:Yum['RansomGuardStart']=Get-Date; return }
        if(((Get-Date)-[datetime]$script:Yum['RansomGuardStart']).TotalSeconds -lt 20){ return }
        if(((Get-Date)-[datetime]$script:Yum['RansomGuardStart']).TotalSeconds -lt 600 -and [bool]$script:Yum['RansomGuardTried']){ return }
        $script:Yum['RansomGuardTried']=$true; $script:Yum['RansomGuardStart']=Get-Date   # another copy guards: try again in 10 min
        # 5.28.4 (GitHub #11): why it is not running is kept, so the Security page never shows a guard that is off as on.
        try{ if(Start-YumRansomGuard){ $script:Yum['RansomGuardProblem']=$null } else { $script:Yum['RansomGuardProblem']=$(if(Test-YumNamedLock -Name 'Local\YUMRAM-RansomGuard' -Semaphore){'another'}else{'Documents, Desktop and Pictures could not be found'}) } }   # 5.29.3: "another" only when another one really runs it
        catch{ $script:Yum['RansomGuardProblem']=[string]$_.Exception.Message; try{ Write-YumLogException -Context 'Ransomware guard did not start' -Exception $_.Exception }catch{} }
        return
    }
    $note=$null; while($script:YumRansomGuard.Notes.TryDequeue([ref]$note)){ try{ Write-YumLog $note }catch{} }
}

function Get-YumRansomQuestion {
    # What the question says, in parts (WORDS-QUESTIONS-5293-QA, version 3): Heading, Path, Body (paragraphs), Choices (End / Resume).
    param($Incident)
    $name=$(if([string]$Incident.Name){[string]$Incident.Name}else{'PID {0}' -f [int]$Incident.Pid}); $reason=[string]$Incident.Reason
    $folder=$(if([string]$Incident.File){ Split-Path -Parent ([string]$Incident.File) }else{ '' })   # 5.28.8 (QA): a pause kept by 5.28.7 has no file name
    $where=$(if($folder){' in {0}' -f $folder}else{''})
    $body=New-Object System.Collections.Generic.List[string]
    if(-not $Incident.Pid){
        # 5.28.4 (#18): nobody held the files, so nothing was paused. The busiest writer is only named - it may be innocent.
        $body.Add(('Something {0}{1}. YUMRAM could not tell which program did it, so nothing was paused.' -f $reason,$where))
        if([string]$Incident.SuspectName){ $body.Add(('The program writing the most files at that moment was {0} ({1}). That alone does not prove it did this, so YUMRAM did not pause it.' -f $Incident.SuspectName,$Incident.SuspectPath)) }
        $body.Add('If you did not do this yourself, run a Full scan on the Security page and keep a backup of your files.')
        return [pscustomobject]@{Heading='Something is changing your files';Path='';Body=$body.ToArray();Choices=@()}
    }
    $restored=($Incident.PSObject.Properties['Restored'] -and [bool]$Incident.Restored); $paused=[bool]$Incident.Paused
    $head=$(if(-not $paused){'Something is changing your files, and YUMRAM couldn''t pause this program: {0}'}elseif($restored){'This program is still paused: {0}'}else{'YUMRAM paused a program: {0}'}) -f $name
    $end=$(if($paused){'It stays paused until you choose.'}else{'It''s still running.'})
    # A record from an older version can be without the reason, or hold only "acted like ransomware".
    if($reason -and $reason -ne 'acted like ransomware'){
        $why=$(if($paused){'YUMRAM paused {0} because it had one of these files open.'}else{'{0} had one of these files open.'}) -f $name
        $body.Add(('Something {0}{1}. Ransomware does this while it locks your files. {2} It may only have been reading the file, as backup and sync programs do. {3}' -f $reason,$where,$why,$end))
    }else{ $body.Add($end) }
    $others=@(); if($Incident.PSObject.Properties['Others']){ $others=@($Incident.Others | Where-Object { $_ }) }
    if($others.Count){ $body.Add(('These programs also had one of the files open, and YUMRAM didn''t pause them: {0}{1}' -f (($others | Select-Object -First 5) -join ', '),$(if($others.Count -gt 5){' and {0} more' -f ($others.Count-5)}else{''}))) }
    $go=$(if($paused){'Let it carry on'}else{'Leave it running'})
    return [pscustomobject]@{Heading=$head;Path=[string]$Incident.ExePath;Body=$body.ToArray();Choices=@(
        [pscustomobject]@{Action='End';Button='End it';Help='YUMRAM ends the program and moves its file to quarantine if it can.';Text='YUMRAM ends the program and moves its file to quarantine if it can. You can put the file back later. Anything not saved in the program is lost.'}
        [pscustomobject]@{Action='Resume';Button=$go;Help='If it''s the one changing your files, it goes on doing that.';Text='only if you know this program and trust it. If it''s the one changing your files, it goes on doing that.'})}
}

function Get-YumRansomIncidentText {
    # The question as plain text: for the plain box that is shown when the window can't be built.
    param($Incident,[switch]$NoChoices)
    $q=Get-YumRansomQuestion -Incident $Incident
    return ((@($q.Heading)+@($q.Path)+@($q.Body)+@(if(-not $NoChoices){ $q.Choices | ForEach-Object { '{0}: {1}' -f $_.Button,$_.Text } }) | Where-Object { $_ }) -join "`n`n")
}

function Set-YumRansomText {
    # Fills a read-only text field: paragraphs of (text, bold) pieces. The keyboard starts in it, so a screen reader reads it.
    param($Box,[object[]]$Paragraphs,[string]$Name)
    $Box.Document.Blocks.Clear()
    foreach($p in $Paragraphs){
        $para=New-Object System.Windows.Documents.Paragraph; $para.Margin=New-Object System.Windows.Thickness(0,0,0,$(if($p.PSObject.Properties['Last']){0}else{10}))
        foreach($r in $p.Runs){ $run=New-Object System.Windows.Documents.Run([string]$r[0]); if($r[1]){ $run.FontWeight=[System.Windows.FontWeights]::SemiBold }; $para.Inlines.Add($run) }
        if($p.Style -eq 'Heading'){ $para.FontSize=18 }elseif($p.Style -eq 'Muted'){ try{ $para.Foreground=$Box.FindResource('TextMuted') }catch{} }
        $Box.Document.Blocks.Add($para)
    }
    if($Name){ [System.Windows.Automation.AutomationProperties]::SetName($Box,$Name) }   # without a heading the box keeps the window's own name
}

function Test-YumRansomReady {
    # The buttons work once nothing has been pressed for a second while the window is in front: many games use Tab and Space.
    # -Press: this is a new press, so before that the second starts again. Once they work they do until something else is in front.
    param([hashtable]$St,[switch]$Press)
    if(-not $St.Active){ return $false }
    if(-not (Update-YumRansomInFront -St $St)){ return $false }   # 5.29.3: Windows says another program is in front
    if($St.Ready){ return $true }
    $now=$St.Watch.ElapsedMilliseconds+[long]$St.Shift
    if(($now-[long]$St.Since) -ge 1000){ $St.Ready=$true; return $true }
    if($Press){ $St.Since=$now }
    return $false
}
function Test-YumRansomInFront {
    # 5.29.3: "in front" is what Windows says at this moment, not what the window was told when it was shown: a window shown
    # while another program has the keyboard is told it is active without ever being in front. Without a handle, or when
    # Windows can't be asked, the window's own word counts as before, so the question can always be answered.
    param([hashtable]$St)
    if($St.ContainsKey('FrontCheck') -and $St.FrontCheck){ return [bool](& $St.FrontCheck) }
    if(-not $St.ContainsKey('Hwnd') -or [IntPtr]$St.Hwnd -eq [IntPtr]::Zero){ return $true }
    try{ return ([YumRamNative]::GetForegroundWindow() -eq [IntPtr]$St.Hwnd) }catch{ return $true }
}
function Update-YumRansomInFront {
    # Coming to the front starts the second anew, also when a press is what brought the window there. Looked at four times
    # a second and at every press.
    param([hashtable]$St)
    if(-not ($St.ContainsKey('FrontCheck') -and $St.FrontCheck) -and (-not $St.ContainsKey('Hwnd') -or [IntPtr]$St.Hwnd -eq [IntPtr]::Zero)){ return $true }   # no handle yet: nothing to ask Windows about, the window's own word counts
    $f=Test-YumRansomInFront -St $St
    $was=$(if($St.ContainsKey('InFront')){ [bool]$St.InFront }else{ $f })
    if($f -and -not $was){ $St.Since=$St.Watch.ElapsedMilliseconds+[long]$St.Shift; $St.Ready=$false }
    if(-not $f){ $St.Ready=$false }
    $St.InFront=$f
    return $f
}
function Set-YumRansomActive {
    param([hashtable]$St,[bool]$Active)
    if($Active -and -not $St.Active){ $St.Since=$St.Watch.ElapsedMilliseconds+[long]$St.Shift; $St.Ready=$false }
    if(-not $Active){ $St.Ready=$false; $St.Press=$false }
    $St.Active=$Active
}
function Test-YumRansomClick {
    # A press counts only when it began while the buttons worked and no alarm came in between. Without a press (a screen reader or
    # speech program pressed the button) the second alone decides.
    param([hashtable]$St)
    if($St.Press){ return [bool]$St.PressOk }
    return (Test-YumRansomReady -St $St)
}

function New-YumRansomWindow {
    # The guard's own window (lines 185, 235, 250), not shown yet: no X, no default button, both buttons alike. What it needs is in its Tag.
    param($Incident,$Question)
    $xaml=@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM ransomware guard" UseLayoutRounding="True" Width="560" SizeToContent="Height" WindowStartupLocation="CenterScreen" ResizeMode="NoResize" ShowInTaskbar="True"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{StaticResource UiFont}" FontSize="14">
  <Grid Margin="22,18,22,16">
    <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <DockPanel>
      <TextBlock DockPanel.Dock="Left" Text="&#xE7BA;" FontFamily="{StaticResource IconFont}" FontSize="22" Foreground="{StaticResource Warning}" VerticalAlignment="Top" Margin="0,2,10,0"/>
      <RichTextBox x:Name="Body" AutomationProperties.Name="YUMRAM ransomware guard" IsReadOnly="True" IsReadOnlyCaretVisible="True" IsUndoEnabled="False" BorderThickness="0" Background="Transparent" Foreground="{StaticResource Text}" CaretBrush="{StaticResource Text}" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" TabIndex="0"><FlowDocument PagePadding="0"/></RichTextBox>
    </DockPanel>
    <Border x:Name="AlarmBox" Grid.Row="1" Visibility="Collapsed" Margin="0,6,0,0" Padding="0,10,0,0" BorderBrush="{StaticResource Line}" BorderThickness="0,1,0,0">
      <DockPanel>
        <TextBlock DockPanel.Dock="Left" Text="&#xE7BA;" FontFamily="{StaticResource IconFont}" FontSize="18" Foreground="{StaticResource Warning}" VerticalAlignment="Top" Margin="2,1,12,0"/>
        <RichTextBox x:Name="Alarm" IsReadOnly="True" IsReadOnlyCaretVisible="True" IsUndoEnabled="False" BorderThickness="0" Background="Transparent" Foreground="{StaticResource Text}" CaretBrush="{StaticResource Text}" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled" TabIndex="1"><FlowDocument PagePadding="0"/></RichTextBox>
      </DockPanel>
    </Border>
    <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
      <Button x:Name="End" Style="{StaticResource GhostButton}" MinWidth="110" TabIndex="2"/>
      <Button x:Name="Resume" Style="{StaticResource GhostButton}" MinWidth="110" Margin="16,0,0,0" TabIndex="3"/>
    </StackPanel>
  </Grid>
</Window>
"@
    try{ Initialize-YumTheme }catch{}
    $w=[Windows.Markup.XamlReader]::Parse($xaml); $w.MaxHeight=[System.Windows.SystemParameters]::WorkArea.Height
    $st=@{Incident=$Incident;Window=$w;Watch=[Diagnostics.Stopwatch]::StartNew();Shift=0;Since=0;Active=$false;Ready=$false;Press=$false;PressOk=$false;Answered=$false;Ending=$false;NonePaused=$false;AlarmText='';WasFull=$false;Front=$null;Hwnd=[IntPtr]::Zero;InFront=$false;FrontWatch=$null}
    $w.Tag=$st
    $text=@([pscustomobject]@{Style='Heading';Runs=@(,@($Question.Heading,$true))})
    if($Question.Path){ $text+=[pscustomobject]@{Style='Muted';Runs=@(,@($Question.Path,$false))} }
    foreach($p in $Question.Body){ $text+=[pscustomobject]@{Style='';Runs=@(,@($p,$false))} }
    foreach($c in $Question.Choices){ $text+=[pscustomobject]@{Style='';Runs=@(@(($c.Button+':'),$true),@((' '+$c.Text),$false))} }
    Set-YumRansomText -Box $w.FindName('Body') -Paragraphs $text -Name $Question.Heading
    if(@($Question.Choices).Count){ foreach($c in $Question.Choices){ $b=$w.FindName($c.Action); $b.Content=$c.Button; [System.Windows.Automation.AutomationProperties]::SetHelpText($b,$c.Help) } }
    else{ $w.FindName('End').Visibility='Collapsed'; $w.FindName('Resume').Content='OK' }   # program not known: nothing to choose
    foreach($n in 'End','Resume'){
        $b=$w.FindName($n); $b.Tag=@{S=$st;Action=$n}
        $b.Add_Click({param($s,$e) try{ if(Test-YumRansomClick -St $s.Tag.S){ Complete-YumRansomQuestion -St $s.Tag.S -Action $s.Tag.Action } }catch{ try{ Write-YumLogException -Context 'Ransomware question' -Exception $_.Exception }catch{} } })
    }
    # A press from before the buttons work goes nowhere; a key held down never counts as a new press.
    $w.Add_PreviewKeyDown({param($s,$e)
        $st=$s.Tag; $sys=($e.Key -eq [System.Windows.Input.Key]::System)
        if($e.IsRepeat){ if(-not $st.Ready -or $e.Key -in [System.Windows.Input.Key]::Space,[System.Windows.Input.Key]::Return){ if(-not $sys){ $e.Handled=$true } }; return }
        $ok=Test-YumRansomReady -St $st -Press; $st.Press=$true; $st.PressOk=$ok; if(-not $ok -and -not $sys){ $e.Handled=$true }
    })
    $w.Add_PreviewMouseDown({param($s,$e) $st=$s.Tag; $ok=Test-YumRansomReady -St $st -Press; $st.Press=$true; $st.PressOk=$ok; if(-not $ok){ $e.Handled=$true } })
    $w.AddHandler([System.Windows.Input.Keyboard]::KeyUpEvent,[System.Windows.Input.KeyEventHandler]{param($s,$e) $s.Tag.Press=$false},$true)
    $w.AddHandler([System.Windows.Input.Mouse]::MouseUpEvent,[System.Windows.Input.MouseButtonEventHandler]{param($s,$e) $s.Tag.Press=$false},$true)
    $w.Add_Activated({param($s,$e) Set-YumRansomActive -St $s.Tag -Active $true; $s.Topmost=$false })
    $w.Add_Deactivated({param($s,$e) Set-YumRansomActive -St $s.Tag -Active $false })
    $w.Add_Loaded({param($s,$e) try{ [void]$s.FindName('Body').Focus() }catch{} })
    $w.Add_SourceInitialized({param($s,$e)
        try{ Set-YumWindowLook -Window $s }catch{}
        try{
            $h=(New-Object System.Windows.Interop.WindowInteropHelper($s)).Handle; $s.Tag.Hwnd=$h; [YumFlashNative]::HideClose($h)
            # Signing out or shutting down is never held up: the program stays paused and is asked about at the next start.
            [System.Windows.Interop.HwndSource]::FromHwnd($h).AddHook([System.Windows.Interop.HwndSourceHook]{ param($h,$msg,$wp,$lp,[ref]$handled) if($msg -eq 0x11 -or $msg -eq 0x16){ try{ $script:Yum['RansomWindow'].Tag.Ending=($msg -eq 0x11 -or $wp -ne [IntPtr]::Zero) }catch{} }; [IntPtr]::Zero })
        }catch{ try{ Write-YumLogException -Context 'Ransomware question window' -Exception $_.Exception }catch{} }
    })
    $w.Add_Closing({param($s,$e) $st=$s.Tag; if(-not $st.Answered -and -not $st.Ending -and -not [bool]$script:Yum['ExitRequested']){ $e.Cancel=$true } })   # closing is no answer
    $w.Add_Loaded({param($s,$e) try{ $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromMilliseconds(250); $t.Tag=$s.Tag; $t.Add_Tick({param($x,$y) try{ [void](Update-YumRansomInFront -St $x.Tag) }catch{} }); $s.Tag.FrontWatch=$t; $t.Start() }catch{} })
    $w.Add_Closed({param($s,$e) if($s.Tag.Front){ $s.Tag.Front.Stop() }; if($s.Tag.FrontWatch){ $s.Tag.FrontWatch.Stop() }; if([object]::ReferenceEquals($script:Yum['RansomWindow'],$s)){ $script:Yum['RansomWindow']=$null; $script:Yum['RansomDialogOpen']=$false } })
    return $w
}

function Complete-YumRansomQuestion {
    param([hashtable]$St,[ValidateSet('End','Resume')][string]$Action)
    if($St.Answered){ return }
    $St.Answered=$true; $St.Window.Close()
    if(-not $St.Incident.Pid){ return }
    $r=Invoke-YumRansomIncidentAction -Incident $St.Incident -Action $Action
    try{ Show-YumToast -Text ([string]$r.Message) -Kind $(if($Action -eq 'End'){'Ok'}else{'Warn'}) }catch{}
}

function Set-YumRansomFront {
    # Brings the open question to the front. When Windows doesn't allow it (a full-screen game), the taskbar button flashes and
    # YUMRAM asks for the front once more when nothing is full screen any more.
    param([switch]$Sound)
    $w=$script:Yum['RansomWindow']; if($null -eq $w){ return }
    if($Sound){ try{ [System.Media.SystemSounds]::Exclamation.Play() }catch{} }
    if($w.WindowState -eq [System.Windows.WindowState]::Minimized){ $w.WindowState=[System.Windows.WindowState]::Normal }
    if($w.IsActive){ return }
    $w.Topmost=$true; [void]$w.Activate(); if($w.IsActive){ $w.Topmost=$false; return }
    try{ [void][YumFlashNative]::FlashUntilFront((New-Object System.Windows.Interop.WindowInteropHelper($w)).Handle) }catch{}
    $st=$w.Tag; if($null -ne $st.Front){ $st.Front.Start(); return }
    $t=New-Object System.Windows.Threading.DispatcherTimer; $t.Interval=[TimeSpan]::FromSeconds(1); $t.Tag=$w; $st.Front=$t
    $t.Add_Tick({param($s,$e) try{
        $w=$s.Tag; if($w.IsActive){ $s.Stop(); return }
        $full=$false; $ft='YumRamFullScreen' -as [type]; if($ft){ $full=[bool]$ft::IsFullScreen() }
        if($w.Tag.WasFull -and -not $full){ [void]$w.Activate() }
        $w.Tag.WasFull=$full
    }catch{} })
    $t.Start()
}

function Add-YumRansomAlarm {
    # Another alarm while a question is open (WORDS-SECOND-ALARM-QA, version 1): said in the open window at once. The keyboard goes to
    # the sentence only when it is new, so somebody with only a keyboard still gets to the buttons.
    param($Incident)
    $w=$script:Yum['RansomWindow']; if($null -eq $w){ return }
    $st=$w.Tag; $st.PressOk=$false   # a press going on right now never counts
    if(-not [bool]$Incident.Paused){ $st.NonePaused=$true }
    if($st.NonePaused){ $lead='There''s been another alarm, and nothing was paused this time.'; $rest=' Your files may still be changing. Once you answer here, YUMRAM shows you what it found.' }
    else{ $next=@($script:Yum['RansomPending'] | Where-Object { $_ -and [bool]$_.Paused } | Select-Object -First 1); $lead='There''s been another alarm.'; $rest=' YUMRAM also paused {0} and asks you about it next.' -f $(if($next.Count){[string]$next[0].Name}else{[string]$Incident.Name}) }
    $front=$w.IsActive; $new=($st.AlarmText -cne ($lead+$rest))
    if($new){
        $st.AlarmText=$lead+$rest
        Set-YumRansomText -Box $w.FindName('Alarm') -Paragraphs @([pscustomobject]@{Style='';Last=$true;Runs=@(@($lead,$true),@($rest,$false))}) -Name $lead
        $w.FindName('AlarmBox').Visibility='Visible'; $w.UpdateLayout(); [void]$w.FindName('Alarm').Focus()
    }
    if($new -or -not $front){ Set-YumRansomFront -Sound }
}

function Write-YumRansomAlarm {
    param($Incident)
    try{
        Write-YumLog ('Ransomware guard alarm: {0} ({1}) {2} - {3}; paused: {4}.' -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$Incident.File,$Incident.Paused)
        $o=@($Incident.Others | Where-Object { $_ }); if($o.Count){ Write-YumLog ('Ransomware guard: also had one of the files open, not paused: {0}.' -f ($o -join ', ')) }
        if([string]$Incident.SuspectName){ Write-YumLog ('Ransomware guard: writing the most files right after the alarm, not paused: {0} ({1}).' -f $Incident.SuspectName,$Incident.SuspectPath) }
    }catch{}
}
function Receive-YumRansomAlarms {
    # Every alarm is written to the log when it happens and kept until it has been asked about - also while a question is open.
    $inc=$null
    while($script:YumRansomGuard -and $script:YumRansomGuard.Incidents.TryDequeue([ref]$inc)){ Write-YumRansomAlarm -Incident $inc; Add-YumRansomPending $inc; try{ Add-YumRansomAlarm -Incident $inc }catch{ try{ Write-YumLogException -Context 'Ransomware guard: second alarm' -Exception $_.Exception }catch{} } }
}
function Get-YumRansomNotice {
    # The message beside the clock, for each case its own. A program still paused from before gets none: its question opens.
    param($Incident)
    if($Incident.PSObject.Properties['Restored'] -and [bool]$Incident.Restored){ return $null }
    if(-not $Incident.Pid){ return [pscustomobject]@{Title='Something is changing your files';Text='It looks like ransomware. YUMRAM doesn''t know which program it is, and nothing was paused. Open YUMRAM to see what to do.'} }
    if($Incident.Paused){ return [pscustomobject]@{Title='YUMRAM paused a program';Text=('Something is changing your files the way ransomware does. YUMRAM paused {0}. Open YUMRAM to choose what happens.' -f $Incident.Name)} }
    return [pscustomobject]@{Title='YUMRAM couldn''t pause a program';Text=('Something is changing your files the way ransomware does, and {0} is still running. Open YUMRAM to choose what happens.' -f $Incident.Name)}
}

function Invoke-YumRansomIncidentAction {
    # End = stop the program and quarantine its file (never a Windows file - those are only stopped). Otherwise resume it.
    param($Incident,[ValidateSet('End','Resume')][string]$Action)
    if(-not $Incident.Pid){ return [pscustomobject]@{Success=$true;Message=''} }
    if($Action -eq 'Resume'){
        $ok=$true; if($Incident.Paused){ $ok=[YumScan.RansomGuard]::ResumeLeased([int]$Incident.Pid,[long]$Incident.StartTime) }   # only that same program instance
        try{ Write-YumLog ('Ransomware guard: you let {0} carry on.' -f $Incident.ExePath) }catch{}
        return [pscustomobject]@{Success=$ok;Message=$(if($ok){'{0} carries on.' -f $Incident.Name}else{'{0} could not be resumed - it may have closed.' -f $Incident.Name})}
    }
    # 5.28.4 (#18): only the same program instance (ID + start time) - never one that reused the ID.
    $ended=[YumScan.RansomGuard]::EndProcess([int]$Incident.Pid,[long]$Incident.StartTime)
    $path=[string]$Incident.ExePath; $win=([string]$env:windir).TrimEnd('\')+'\'
    $msg=$(if($ended){'{0} was ended.' -f $Incident.Name}else{'{0} had already closed (nothing else was ended).' -f $Incident.Name})
    if($path -and -not $path.StartsWith($win,[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($path)){
        Start-Sleep -Milliseconds 500
        # 5.28.4 (#18 + #15): only the exact file that was running at the alarm (hash + file ID read then) is moved.
        $sha=$(if($Incident.PSObject.Properties['ExeSha256']){[string]$Incident.ExeSha256}else{''}); $fid=$(if($Incident.PSObject.Properties['ExeFileId']){[string]$Incident.ExeFileId}else{''})
        # 5.28.6 (GitHub #38): the messages named a scan button that does not exist - the real one is "Scan a folder".
        if(-not $sha -or -not $fid){ $msg='{0} It was not moved to quarantine: YUMRAM could not read which file it was at the alarm. Scan its folder with "Scan a folder" on the Security page: {1}' -f $msg,$path }
        else{
            $q=Move-YumToQuarantine -Path $path -Threat 'Ransomware behaviour (decoy files)' -Sha256 $sha -FileId $fid -WaitSeconds 10
            $msg=$(if($q.Success){'{0} and moved to quarantine.' -f $msg.TrimEnd('.')}elseif($q.PSObject.Properties['Changed'] -and [bool]$q.Changed){'{0} Its file was changed or replaced since the alarm, so it was left alone - scan its folder with "Scan a folder" on the Security page: {1}' -f $msg,$path}else{'{0} Quarantine: {1}' -f $msg,$q.Message})
        }
    }
    try{ Write-YumLog ('Ransomware guard: {0}' -f $msg) }catch{}
    return [pscustomobject]@{Success=$true;Message=$msg}
}

function Get-YumRansomPausedNow {
    # 5.28.8: programs the guard has paused and that are still waiting for an answer (still running, same instance).
    if(-not [IO.File]::Exists((Get-YumRansomPausedFile))){ return @() }
    try{ Initialize-YumRansomGuardType; return @([YumScan.RansomGuard]::PendingIncidents()) }catch{ return @() }
}

function Show-YumRansomExitChoice {
    # 5.28.8 (CEO): asked when you exit YUMRAM while a program is still paused. Returns End / Resume / Keep / Cancel.
    param($Incident)
    try{
        $xaml=@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="YUMRAM ransomware guard" UseLayoutRounding="True" Width="560" SizeToContent="Height" WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="{StaticResource Bg}" Foreground="{StaticResource Text}" FontFamily="{StaticResource UiFont}" FontSize="14">
  <StackPanel Margin="20,16,20,16">
    <RichTextBox x:Name="Body" AutomationProperties.Name="YUMRAM ransomware guard" IsReadOnly="True" IsReadOnlyCaretVisible="True" IsUndoEnabled="False" BorderThickness="0" Background="Transparent" Foreground="{StaticResource Text}" CaretBrush="{StaticResource Text}" Margin="0,0,0,8" TabIndex="0"><FlowDocument PagePadding="0"/></RichTextBox>
    <WrapPanel HorizontalAlignment="Right">
      <Button x:Name="End" Content="End it" Style="{StaticResource GhostButton}" MinWidth="110" Margin="0,0,8,6"/>
      <Button x:Name="Resume" Content="Let it carry on" Style="{StaticResource GhostButton}" MinWidth="110" Margin="0,0,8,6"/>
      <Button x:Name="Keep" Content="Keep it paused and close" Style="{StaticResource GhostButton}" MinWidth="170" Margin="0,0,8,6"/>
      <Button x:Name="Cancel" Content="Don't close" Style="{StaticResource GhostButton}" IsCancel="True" MinWidth="100" Margin="0,0,0,6"/>
    </WrapPanel>
  </StackPanel>
</Window>
"@
        $w=[Windows.Markup.XamlReader]::Parse($xaml)
        $head='A suspicious program is still paused: {0}' -f $Incident.Name
        Set-YumRansomText -Box $w.FindName('Body') -Name $head -Paragraphs @([pscustomobject]@{Style='Heading';Runs=@(,@($head,$true))},[pscustomobject]@{Style='Muted';Runs=@(,@([string]$Incident.ExePath,$false))},[pscustomobject]@{Style='';Runs=@(,@('YUMRAM paused it because it acted like ransomware. End it, let it carry on, or keep it paused and close YUMRAM - then it stays paused, and YUMRAM asks again the next time it starts.',$false))})
        [System.Windows.Automation.AutomationProperties]::SetHelpText($w.FindName('End'),'YUMRAM ends the program and moves its file to quarantine if it can.'); [System.Windows.Automation.AutomationProperties]::SetHelpText($w.FindName('Resume'),'If it''s the one changing your files, it goes on doing that.')
        $w.Add_Loaded({param($s,$e) try{ [void]$s.FindName('Body').Focus() }catch{} })
        $st=@{Choice='Cancel';Window=$w}
        foreach($n in 'End','Resume','Keep','Cancel'){ $b=$w.FindName($n); $b.Tag=@{S=$st;C=$n}; $b.Add_Click({param($s,$e) $s.Tag.S.Choice=$s.Tag.C; $s.Tag.S.Window.Close()}) }
        try{ $w.Owner=$script:Yum.Window }catch{}
        [void]$w.ShowDialog()
        return [string]$st.Choice
    }catch{ try{ Write-YumLogException -Context 'Ransomware exit question failed' -Exception $_.Exception }catch{}; return 'Keep' }
}

function Confirm-YumExitWithPausedPrograms {
    # 5.28.8 (CEO): exiting YUMRAM with a program still paused asks first, so nobody is left with a frozen program they do
    # not know about. Returns $true to go on closing ($false: "Don't close"). Keeping it paused is allowed - the next
    # start asks again. Restarts (administrator, update, theme) do not ask: the new copy asks straight away.
    param([scriptblock]$Ask={ param($i) Show-YumRansomExitChoice -Incident $i })
    # 5.29.3: already asking about a program - that question comes to the front, and YUMRAM stays open until it is answered.
    if($null -ne $script:Yum['RansomWindow'] -and [int]$script:Yum['RansomWindow'].Tag.Incident.Pid){ Set-YumRansomFront; return $false }
    foreach($inc in @(Get-YumRansomPausedNow)){
        $a=[string](& $Ask $inc)
        if($a -eq 'End' -or $a -eq 'Resume'){ $r=Invoke-YumRansomIncidentAction -Incident $inc -Action $a; try{ Write-YumLog ('Ransomware guard (on exit): {0}' -f $r.Message) }catch{} }
        elseif($a -eq 'Keep'){ try{ Write-YumLog ('Ransomware guard: {0} stays paused while YUMRAM is closed; asked again at the next start.' -f $inc.ExePath) }catch{} }
        else{ return $false }
    }
    return $true
}

function Show-YumRansomIncident {
    # Opens the question in its own window and returns; the answer is handled in Complete-YumRansomQuestion.
    param($Incident)
    if($Incident.PSObject.Properties['Restored'] -and [bool]$Incident.Restored){ try{ Write-YumLog ('Ransomware guard: {0} is still paused from before; asked again.' -f $Incident.ExePath) }catch{} }
    try{ $n=Get-YumRansomNotice -Incident $Incident; if($n){ Show-YumTrayNotice -Title $n.Title -Text $n.Text -Warning } }catch{}
    # 5.28.8 (QA): a record that cannot be described in full is still asked about - never left paused without a question.
    $q=$null; try{ $q=Get-YumRansomQuestion -Incident $Incident }catch{ try{ Write-YumLogException -Context 'Ransomware question text failed' -Exception $_.Exception }catch{} }
    if(-not $q){ $q=Get-YumRansomQuestion -Incident ([pscustomobject]@{Pid=[int]$Incident.Pid;Name=[string]$Incident.Name;ExePath=[string]$Incident.ExePath;Paused=[bool]$Incident.Paused;Reason='';File='';SuspectName='';SuspectPath=''}) }
    $script:Yum['RansomDialogOpen']=$true
    try{ $w=New-YumRansomWindow -Incident $Incident -Question $q; $script:Yum['RansomWindow']=$w; $w.Topmost=$true; $w.Show(); Set-YumRansomFront -Sound; return }
    catch{ try{ Write-YumLogException -Context 'Ransomware question window failed' -Exception $_.Exception }catch{} }
    # No window: one plain box with only OK. Never Yes / No, where Enter says yes. A paused program stays paused; the next start asks again.
    $script:Yum['RansomWindow']=$null
    try{ [void][System.Windows.MessageBox]::Show(((@($q.Heading)+@($q.Path)+@($q.Body) | Where-Object { $_ }) -join "`n`n"),'YUMRAM ransomware guard','OK','Warning') }finally{ $script:Yum['RansomDialogOpen']=$false }
}

function Get-YumRansomGuardHealthText {
    # 5.28.4 (#18): the strip on the Security page says what is really covered - never "on" for a folder whose changes were lost.
    param($Status=(Get-YumRansomGuardStatus))
    $name={ param($f) $n=[IO.Path]::GetFileName(([string]$f).TrimEnd('\')); if($n){$n}else{[string]$f} }
    $bad=@($Status.Folders | Where-Object { $_.State -in 'Degraded','Unavailable' })
    $lim=@($Status.Folders | Where-Object { $_.State -eq 'Limited' })
    if($bad.Count){ return ('  •  ransomware guard on - {0}: {1} (watching again shortly; decoys are still checked every 2 s)' -f (($bad | ForEach-Object { & $name $_.Folder }) -join ', '),$bad[0].Detail) }
    if($lim.Count){ return ('  •  ransomware guard on ({0}: network folder, changes can be missed)' -f (($lim | ForEach-Object { & $name $_.Folder }) -join ', ')) }
    return ('  •  ransomware guard on ({0})' -f ((@($Status.Folders) | ForEach-Object { & $name $_.Folder }) -join ', '))
}
function Get-YumRansomGuardSwitchText {
    # 5.29.3 (Q-021): the message after "Turn on" - what happened, not what was asked for.
    $s=Get-YumRansomGuardStatus
    if($s.Running){ return 'Ransomware guard is on - a program that locks the hidden decoy files is paused within moments' }
    $r=New-YumRansomGuardRow -Status $s
    return ('Ransomware guard is switched on. {0}' -f [string]$r.Text)
}
function Test-YumRansomGuardLate {
    # 5.29.3 (Q-021): it normally starts 20 s after the window's timer first asks; after 60 s without it, "starting" is not true.
    param($Started=$script:Yum['RansomGuardStart'])
    if($null -eq $Started){ return ((Get-YumAppAgeSeconds) -gt 180) }
    return (((Get-Date)-[datetime]$Started).TotalSeconds -ge 60)
}
function Get-YumRansomGuardOffText {
    # 5.28.4 (GitHub #11): switched on but not running - say so, and why.
    # 5.29.3 (Q-021): "tries again" only while the window's timer, which does the trying, is alive.
    param([object]$Problem=$script:Yum['RansomGuardProblem'],$Started=$script:Yum['RansomGuardStart'],[bool]$TimerStopped=(Test-YumWindowTimerStopped),[bool]$Elsewhere=(Test-YumNamedLock -Name 'Local\YUMRAM-RansomGuard' -Semaphore))
    $dot=[string][char]0x2022
    if([string]$Problem -eq 'another' -and $Elsewhere){ return ('  {0}  ransomware guard runs in your other YUMRAM window' -f $dot) }
    if($TimerStopped){ return ('  {0}  ransomware guard NOT running (the part of YUMRAM that starts it has stopped) - press Restart YUMRAM in the list below' -f $dot) }
    if($null -eq $Problem -or [string]$Problem -eq ''){
        if(-not (Test-YumRansomGuardLate -Started $Started)){ return ('  {0}  ransomware guard starting' -f $dot) }
        return ('  {0}  ransomware guard NOT running (it did not start) - press Start it now in the list below' -f $dot)
    }
    if([string]$Problem -eq 'another'){ return ('  {0}  ransomware guard NOT running (another YUMRAM window ran it and has closed) - this one takes over within 10 minutes' -f $dot) }
    return ('  {0}  ransomware guard NOT running ({1}) - YUMRAM tries again every 10 minutes' -f $dot,([string]$Problem).TrimEnd('.'))
}