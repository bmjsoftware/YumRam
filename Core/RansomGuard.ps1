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
        $inc=$null; try{ while($script:YumRansomGuard.Incidents.TryDequeue([ref]$inc)){ Add-YumRansomPending $inc } }catch{}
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
    if(-not [bool]$script:Yum['RansomDialogOpen'] -and $null -ne $script:Yum['RansomPending'] -and $script:Yum['RansomPending'].Count -gt 0){
        $inc=$script:Yum['RansomPending'][0]; $script:Yum['RansomPending'].RemoveAt(0)
        $script:Yum['RansomDialogOpen']=$true
        try{ Show-YumRansomIncident -Incident $inc }finally{ $script:Yum['RansomDialogOpen']=$false }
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
    if([bool]$script:Yum['RansomDialogOpen']){ return }   # the timer keeps ticking while the question is open
    $inc=$null
    if(-not $script:YumRansomGuard.Incidents.TryDequeue([ref]$inc)){ return }
    $script:Yum['RansomDialogOpen']=$true
    try{ Show-YumRansomIncident -Incident $inc }finally{ $script:Yum['RansomDialogOpen']=$false }
}

function Get-YumRansomIncidentText {
    param($Incident)
    $folder=$(if([string]$Incident.File){ Split-Path -Parent ([string]$Incident.File) }else{ '' })   # 5.28.8 (QA): a pause kept by 5.28.7 has no file name
    if($Incident.Pid -and $Incident.Paused){
        # 5.28.8 (QA/CEO): it stays paused until you choose - no timer, and closing YUMRAM does not let it go either.
        $where=$(if($folder){' in {0}' -f $folder}else{''})
        if($Incident.PSObject.Properties['Restored'] -and [bool]$Incident.Restored){
            return ("YUMRAM paused this program earlier because it acted like ransomware. It is still paused and waiting for your answer.`n`n{0}`n{1}{2}`n`nYes: end it and move it to quarantine (you can put it back later).`nNo: it is yours - let it carry on.`n`nIt stays paused until you choose." -f $Incident.Name,$Incident.ExePath,$(if([string]$Incident.Reason){ ("`n`nIt {0}{1}." -f $Incident.Reason,$where) }else{ '' }))
        }
        return ("YUMRAM paused a program that is acting like ransomware.`n`n{0}`n{1}`n`nIt {2}{3} - ransomware does this while it locks your files. It {4}.`n`nYes: end it and move it to quarantine (you can put it back later).`nNo: it is yours - let it carry on.`n`nIt stays paused until you choose." -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$where,$Incident.How)
    }
    if($Incident.Pid){
        return ("A program is acting like ransomware and YUMRAM could not pause it.`n`n{0}`n{1}`n`nIt {2} in {3}.`n`nYes: end it and move it to quarantine.`nNo: leave it." -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$folder)
    }
    # 5.28.4 (#18): nobody held the files, so nothing was paused. The busiest writer is only named - it may be innocent.
    $sus=$(if($Incident.SuspectName){"`n`nThe program writing the most files at that moment was {0} ({1}). That alone does not prove it did this, so YUMRAM did not pause it." -f $Incident.SuspectName,$Incident.SuspectPath}else{''})
    return ("Something {0} in {1}. YUMRAM could not tell which program did it, so nothing was paused.{2}`n`nIf you did not do this yourself, run a Full scan on the Security page and keep a backup of your files." -f $Incident.Reason,$folder,$sus)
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
    <TextBlock x:Name="Head" FontSize="17" FontWeight="SemiBold" TextWrapping="Wrap"/>
    <TextBlock x:Name="Body" Style="{StaticResource Caption}" TextWrapping="Wrap" Margin="0,8,0,16"/>
    <WrapPanel HorizontalAlignment="Right">
      <Button x:Name="End" Content="End it" Style="{StaticResource PrimaryButton}" MinWidth="90" Margin="0,0,8,6"/>
      <Button x:Name="Resume" Content="Let it carry on" MinWidth="110" Margin="0,0,8,6"/>
      <Button x:Name="Keep" Content="Keep it paused and close" MinWidth="170" Margin="0,0,8,6"/>
      <Button x:Name="Cancel" Content="Don't close" IsCancel="True" MinWidth="100" Margin="0,0,0,6"/>
    </WrapPanel>
  </StackPanel>
</Window>
"@
        $w=[Windows.Markup.XamlReader]::Parse($xaml)
        $w.FindName('Head').Text=('A suspicious program is still paused: {0}' -f $Incident.Name)
        $w.FindName('Body').Text=("{0}`n`nYUMRAM paused it because it acted like ransomware. End it, let it carry on, or keep it paused and close YUMRAM - then it stays paused, and YUMRAM asks again the next time it starts." -f $Incident.ExePath)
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
    foreach($inc in @(Get-YumRansomPausedNow)){
        $a=[string](& $Ask $inc)
        if($a -eq 'End' -or $a -eq 'Resume'){ $r=Invoke-YumRansomIncidentAction -Incident $inc -Action $a; try{ Write-YumLog ('Ransomware guard (on exit): {0}' -f $r.Message) }catch{} }
        elseif($a -eq 'Keep'){ try{ Write-YumLog ('Ransomware guard: {0} stays paused while YUMRAM is closed; asked again at the next start.' -f $inc.ExePath) }catch{} }
        else{ return $false }
    }
    return $true
}

function Show-YumRansomIncident {
    param($Incident)
    try{ Write-YumLog ('Ransomware guard alarm: {0} ({1}) {2} - {3}; paused: {4}.' -f $Incident.Name,$Incident.ExePath,$Incident.Reason,$Incident.File,$Incident.Paused) }catch{}
    $who=$(if($Incident.Name){$Incident.Name}else{'Something'})
    try{ Show-YumTrayNotice -Title 'YUMRAM stopped possible ransomware' -Text $(if([string]$Incident.Reason){ '{0} {1}.' -f $who,$Incident.Reason }else{ '{0} is paused and waiting for your answer.' -f $who }) }catch{}
    try{ Show-YumMainWindow }catch{}
    # 5.28.8 (QA): a record that cannot be described in full is still asked about - never left paused without a question.
    $text=$null; try{ $text=Get-YumRansomIncidentText -Incident $Incident }catch{ try{ Write-YumLogException -Context 'Ransomware question text failed' -Exception $_.Exception }catch{} }
    if(-not $text){ $text=("YUMRAM paused this program because it acted like ransomware.`n`n{0}`n{1}`n`nYes: end it and move it to quarantine (you can put it back later).`nNo: it is yours - let it carry on.`n`nIt stays paused until you choose." -f $who,[string]$Incident.ExePath) }
    if(-not $Incident.Pid){ [void][System.Windows.MessageBox]::Show($text,'YUMRAM ransomware guard','OK','Warning'); return }
    $a=[System.Windows.MessageBox]::Show($text,'YUMRAM ransomware guard','YesNo','Warning')
    $r=Invoke-YumRansomIncidentAction -Incident $Incident -Action $(if([string]$a -eq 'Yes'){'End'}else{'Resume'})
    try{ Show-YumToast -Text ([string]$r.Message) -Kind $(if([string]$a -eq 'Yes'){'Ok'}else{'Warn'}) }catch{}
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